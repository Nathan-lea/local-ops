#!/bin/bash
# ==============================================================================
# Docker 健康检查模块
# 用法: source 此文件，或独立执行: bash check-docker.sh
# ==============================================================================
# 检查项: 容器运行状态、镜像数量、磁盘占用
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

# Docker 容器状态
check_docker_containers() {
    local declared_names
    declared_names=$(yaml_list_objects "docker_apps" "name" "$INVENTORY")

    if [[ -z "$declared_names" ]]; then
        print_result "Docker 容器" "PASS" "无声明应用"
        return
    fi

    local total=0 running_count=0 mismatch=0
    while read -r name; do
        [[ -z "$name" ]] && continue
        total=$((total + 1))
        local enabled
        enabled=$(python3 -c "
import yaml
d = yaml.safe_load(open('$INVENTORY'))
for app in d['docker_apps']:
    if app['name'] == '$name':
        print('true' if app.get('enabled', False) else 'false')
        break
" 2>/dev/null)

        local is_running=false
        if docker ps --filter "name=^${name}$" --format '{{.Names}}' 2>/dev/null | grep -q "^${name}$"; then
            is_running=true
            running_count=$((running_count + 1))
        fi

        if [[ "$enabled" == "true" && "$is_running" == "false" ]]; then
            print_result "Docker: $name" "FAIL" "应运行但未运行"
            mismatch=$((mismatch + 1))
        elif [[ "$enabled" == "false" && "$is_running" == "true" ]]; then
            print_result "Docker: $name" "WARN" "已禁用但仍在运行"
            mismatch=$((mismatch + 1))
        fi
    done <<< "$declared_names"

    if [[ "$mismatch" -eq 0 ]]; then
        print_result "Docker 容器" "PASS" "${running_count}/${total} 运行中, 状态匹配"
    fi
}

# Docker 磁盘占用概况
check_docker_disk() {
    local disk_usage
    disk_usage=$(docker system df 2>/dev/null | tail -1 | awk '{print $NF}' || echo "?")
    print_result "Docker 磁盘" "INFO" "总占用: ${disk_usage}"
}

# Docker 运行引擎状态
check_docker_engine() {
    if docker info &>/dev/null; then
        local version
        version=$(docker info --format '{{.ServerVersion}}' 2>/dev/null || true)
        print_result "Docker 引擎" "PASS" "v${version}"
    else
        print_result "Docker 引擎" "FAIL" "守护进程未运行"
    fi
}
