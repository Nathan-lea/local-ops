#!/bin/bash

# ==============================================================================
# local-ops Docker 应用管理脚本
# ==============================================================================
# 功能: 统一管理本地 Docker Compose 应用
# 子命令: up, down, ps, status, logs, renew, exec, prune, top
# ==============================================================================

set -euo pipefail

#RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
#
#log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
#log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
#log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
#log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

SCRIPT_DIR=""
PROJECT_ROOT=""
if [[ ! -d "/scripts" && -d "/local-ops/scripts" ]]; then
  PROJECT_ROOT="/local-ops"
fi
INVENTORY="/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"

usage() {
    cat <<EOF
用法: $0 <命令> [应用名]

命令:
  up [app]       启动所有 enabled 应用（或指定应用）
  down [app]     停止所有应用（或指定应用）
  ps             显示所有声明应用的状态
  status <app>   显示单个应用详情
  logs <app>     实时查看应用日志
  renew [app]    更新镜像并重建容器
  exec <app> <命令>  在运行容器中执行命令（如: docker-apps.sh exec mysql bash）
  prune          清理未使用的 Docker 资源
  top [app]      显示容器资源占用排行

  -h, --help     显示帮助
EOF
    exit 0
}

# --- 辅助函数 ---
get_app_names() {
    yaml_list_objects "docker_apps" "name" "$INVENTORY"
}

get_compose_file() {
    local app="$1"
    python3 -c "
import yaml
d = yaml.safe_load(open('$INVENTORY'))
for item in d['docker_apps']:
    if item['name'] == '$app':
        print(item.get('compose_dir', 'docker/$app'))
        break
" 2>/dev/null
}

is_app_enabled() {
    local app="$1"
    python3 -c "
import yaml
d = yaml.safe_load(open('$INVENTORY'))
for item in d['docker_apps']:
    if item['name'] == '$app':
        print('true' if item.get('enabled', False) else 'false')
        break
" 2>/dev/null
}

compose_cmd() {
    local app="$1"; shift
    local compose_dir compose_file
    compose_dir=$(get_compose_file "$app")
    compose_file="$PROJECT_ROOT/$compose_dir/compose.yaml"
    [[ ! -f "$compose_file" ]] && { log_error "compose 文件不存在: $compose_file"; return 1; }
    docker compose -f "$compose_file" "$@"
}

# --- 子命令: up ---
cmd_up() {
    local app="${1:-}"
    if [[ -n "$app" ]]; then
        log_info "启动 $app..."
        compose_cmd "$app" up -d
        LOG_SUMMARY="up: ${app}"
        log_success "$app 已启动"
        return
    fi
    while read -r name; do
        [[ -z "$name" ]] && continue
        if [[ $(is_app_enabled "$name") == "true" ]]; then
            log_info "启动 $name..."
            compose_cmd "$name" up -d && log_success "$name 已启动" || log_error "$name 启动失败"
        else
            log_info "$name 已禁用，跳过"
        fi
    done < <(get_app_names)
    LOG_SUMMARY="up: all"
}

# --- 子命令: down ---
cmd_down() {
    local app="${1:-}"
    if [[ -n "$app" ]]; then
        log_info "停止 $app..."
        compose_cmd "$app" down
        LOG_SUMMARY="down: ${app}"
        log_success "$app 已停止"
        return
    fi
    while read -r name; do
        [[ -z "$name" ]] && continue
        log_info "停止 $name..."
        compose_cmd "$name" down && log_success "$name 已停止" || log_warn "$name 停止失败"
    done < <(get_app_names)
    LOG_SUMMARY="down: all"
}

# --- 子命令: ps ---
cmd_ps() {
    printf "  %-12s %-10s %-12s %s\n" "应用" "状态" "启用" "端口"
    printf "  %-12s %-10s %-12s %s\n" "----" "----" "----" "----"
    while read -r name; do
        [[ -z "$name" ]] && continue
        local enabled running ports
        enabled=$(is_app_enabled "$name")
        if docker ps --filter "name=^${name}$" --format '{{.Names}}' 2>/dev/null | grep -q "^${name}$"; then
            running="运行中"
            ports=$(docker port "$name" 2>/dev/null | tr '\n' ' ' || echo "-")
        else
            running="已停止"
            ports="-"
        fi
        printf "  %-12s %-10s %-12s %s\n" "$name" "$running" "$enabled" "$ports"
    done < <(get_app_names)
    LOG_SUMMARY="ps"
}

# --- 子命令: status ---
cmd_status() {
    local app="${1:-}"
    [[ -z "$app" ]] && { LOG_SUMMARY="status: 缺少参数"; log_error "请指定应用名"; exit 1; }
    echo "应用: $app"
    echo "compose: $(get_compose_file "$app")/compose.yaml"
    echo "enabled: $(is_app_enabled "$app")"
    echo ""
    compose_cmd "$app" ps
    echo ""
    docker stats --no-stream "$app" 2>/dev/null || true
    LOG_SUMMARY="status: ${app}"
}

# --- 子命令: logs ---
cmd_logs() {
    local app="${1:-}"
    [[ -z "$app" ]] && { LOG_SUMMARY="logs: 缺少参数"; log_error "请指定应用名"; exit 1; }
    LOG_SUMMARY="logs: ${app}"
    compose_cmd "$app" logs -f --tail 100
}

# --- 子命令: renew ---
cmd_renew() {
    local app="${1:-}"
    if [[ -n "$app" ]]; then
        log_info "更新 $app 镜像..."
        compose_cmd "$app" pull
        compose_cmd "$app" up -d
        LOG_SUMMARY="renew: ${app}"
        log_success "$app 已更新"
        return
    fi
    while read -r name; do
        [[ -z "$name" ]] && continue
        if [[ $(is_app_enabled "$name") == "true" ]]; then
            log_info "更新 $name..."
            compose_cmd "$name" pull
            compose_cmd "$name" up -d && log_success "$name 已更新" || log_error "$name 更新失败"
        fi
    done < <(get_app_names)
    LOG_SUMMARY="renew: all"
}

# --- 子命令: exec ---
cmd_exec() {
    local app="${1:-}"
    shift 2>/dev/null || true
    [[ -z "$app" ]] && { LOG_SUMMARY="exec: 缺少参数"; log_error "请指定应用名"; exit 1; }
    [[ $# -eq 0 ]] && { LOG_SUMMARY="exec: 缺少命令"; log_error "请指定要执行的命令"; exit 1; }
    local container
    container=$(docker ps --filter "name=^${app}$" --format '{{.Names}}' 2>/dev/null | head -1)
    [[ -z "$container" ]] && { LOG_SUMMARY="exec: ${app} 未运行"; log_error "容器 $app 未运行"; exit 1; }
    LOG_SUMMARY="exec: ${app} $*"
    log_info "在 $app 中执行: $*"
    docker exec -it "$container" "$@"
}

# --- 子命令: prune ---
cmd_prune() {
    echo ""
    log_info "Docker 系统资源清理"
    echo ""

    local img_count net_count vol_count
    img_count=$(docker images -q 2>/dev/null | wc -l)
    net_count=$(docker network ls -q 2>/dev/null | wc -l)
    vol_count=$(docker volume ls -q 2>/dev/null | wc -l)

    echo "  当前状态:"
    echo "    镜像: ${img_count} 个"
    echo "    网络: ${net_count} 个"
    echo "    卷:   ${vol_count} 个"
    echo ""

    log_info "清理停止的容器..."
    docker container prune -f 2>/dev/null | grep -v "^$" || true

    log_info "清理悬空镜像..."
    docker image prune -f 2>/dev/null | grep -v "^$" || true

    log_info "清理未使用网络..."
    docker network prune -f 2>/dev/null | grep -v "^$" || true

    log_info "清理构建缓存..."
    docker builder prune -f 2>/dev/null | grep -v "^$" || true

    LOG_SUMMARY="prune: 完成"
    log_success "Docker 资源清理完成"
}

# --- 子命令: top ---
cmd_top() {
    local app_filter="${1:-}"
    echo ""
    printf "  %-20s %8s %8s %10s %8s\n" "容器" "CPU%" "MEM%" "MEM使用" "NET I/O"
    printf "  %-20s %8s %8s %10s %8s\n" "----" "----" "----" "------" "------"
    local format_str="{{.Names}}\t{{.CPUPerc}}\t{{.MemPerc}}\t{{.MemUsage}}\t{{.NetIO}}"
    if [[ -n "$app_filter" ]]; then
        docker stats --no-stream --format "$format_str" --filter "name=^${app_filter}$" 2>/dev/null | while IFS=$'\t' read -r name cpu mem musage net; do
            printf "  %-20s %8s %8s %10s %8s\n" "$name" "$cpu" "$mem" "$musage" "$net"
        done
    else
        docker stats --no-stream --format "$format_str" 2>/dev/null | sort -t$'\t' -k2 -rn | while IFS=$'\t' read -r name cpu mem musage net; do
            printf "  %-20s %8s %8s %10s %8s\n" "$name" "$cpu" "$mem" "$musage" "$net"
        done
    fi
    LOG_SUMMARY="top: ${app_filter:-all}"
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
COMMAND="$1"; shift

case "$COMMAND" in
    up)     cmd_up "$@" ;;
    down)   cmd_down "$@" ;;
    ps)     cmd_ps ;;
    status) cmd_status "$@" ;;
    logs)   cmd_logs "$@" ;;
    renew)  cmd_renew "$@" ;;
    exec)   cmd_exec "$@" ;;
    prune)  cmd_prune ;;
    top)    cmd_top "$@" ;;
    -h|--help) usage ;;
    *)      log_error "未知命令: $COMMAND"; usage ;;
esac
