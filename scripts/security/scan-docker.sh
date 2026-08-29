#!/bin/bash
# ==============================================================================
# 安全模块 — Docker 安全检查
# ==============================================================================
# 检查项: 端口暴露、rootless 模式、守护进程配置
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 security.sh 运行"; exit 1; }

# 检查 Docker 端口暴露
check_docker_port_exposure() {
    if ! docker info &>/dev/null; then
        print_result "Docker 端口" "INFO" "Docker 未运行"
        return
    fi

    local found_issue=false
    while read -r container_name; do
        [[ -z "$container_name" ]] && continue
        local host_ports
        host_ports=$(docker port "$container_name" 2>/dev/null || true)
        [[ -z "$host_ports" ]] && continue

        while read -r port_line; do
            [[ -z "$port_line" ]] && continue
            local host_ip
            host_ip=$(echo "$port_line" | grep -oP '\d+\.\d+\.\d+\.\d+' | head -1)
            if [[ "$host_ip" == "0.0.0.0" ]]; then
                local container_port
                container_port=$(echo "$port_line" | cut -d/ -f1 | awk -F: '{print $NF}')
                print_result "Docker: ${container_name}" "CRITICAL" "0.0.0.0:${container_port} → 建议 127.0.0.1:${container_port}"
                found_issue=true
            fi
        done <<< "$host_ports"
    done < <(docker ps --format '{{.Names}}' 2>/dev/null)

    if [[ "$found_issue" == false ]]; then
        print_result "Docker 端口暴露" "PASS" "无 0.0.0.0 绑定"
    fi
}

# 检查 Docker 守护进程配置
check_docker_daemon() {
    if ! docker info &>/dev/null; then
        print_result "Docker 守护进程" "INFO" "Docker 未运行"
        return
    fi

    local rootless
    rootless=$(docker info --format '{{.SecurityOptions}}' 2>/dev/null | grep -o "rootless" || true)
    if [[ -n "$rootless" ]]; then
        print_result "Docker 模式" "PASS" "Rootless 模式"
    else
        local username
        username=$(docker info 2>/dev/null | grep "^Username" || true)
        print_result "Docker 模式" "INFO" "传统模式（需 root 权限）"
    fi
}
