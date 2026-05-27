#!/bin/bash

# ==============================================================================
# local-ops Docker 应用管理脚本
# ==============================================================================
# 功能: 统一管理本地 Docker Compose 应用
# 子命令: up, down, ps, status, logs, renew
# ==============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"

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

  -h, --help     显示帮助
EOF
    exit 0
}

# 获取所有声明的应用名
get_app_names() {
    yaml_list_objects "docker_apps" "name" "$INVENTORY"
}

# 获取应用 compose 文件路径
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

# 获取应用 enabled 状态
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

# 运行 docker compose
compose_cmd() {
    local app="$1"
    shift
    local compose_dir
    compose_dir=$(get_compose_file "$app")
    local compose_file="$PROJECT_ROOT/$compose_dir/compose.yaml"

    if [[ ! -f "$compose_file" ]]; then
        log_error "compose 文件不存在: $compose_file"
        return 1
    fi

    docker compose -f "$compose_file" "$@"
}

# --- 子命令: up ---
cmd_up() {
    local app="${1:-}"

    if [[ -n "$app" ]]; then
        log_info "启动 $app..."
        compose_cmd "$app" up -d
        log_success "$app 已启动"
        return
    fi

    # 启动所有 enabled 应用
    while read -r name; do
        [[ -z "$name" ]] && continue
        if [[ $(is_app_enabled "$name") == "true" ]]; then
            log_info "启动 $name..."
            compose_cmd "$name" up -d && log_success "$name 已启动" || log_error "$name 启动失败"
        else
            log_info "$name 已禁用，跳过"
        fi
    done < <(get_app_names)
}

# --- 子命令: down ---
cmd_down() {
    local app="${1:-}"

    if [[ -n "$app" ]]; then
        log_info "停止 $app..."
        compose_cmd "$app" down
        log_success "$app 已停止"
        return
    fi

    while read -r name; do
        [[ -z "$name" ]] && continue
        log_info "停止 $name..."
        compose_cmd "$name" down && log_success "$name 已停止" || log_warn "$name 停止失败"
    done < <(get_app_names)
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
}

# --- 子命令: status ---
cmd_status() {
    local app="${1:-}"
    [[ -z "$app" ]] && { log_error "请指定应用名"; exit 1; }

    echo "应用: $app"
    echo "compose: $(get_compose_file "$app")/compose.yaml"
    echo "enabled: $(is_app_enabled "$app")"
    echo ""
    compose_cmd "$app" ps
    echo ""
    docker stats --no-stream "$app" 2>/dev/null || true
}

# --- 子命令: logs ---
cmd_logs() {
    local app="${1:-}"
    [[ -z "$app" ]] && { log_error "请指定应用名"; exit 1; }
    compose_cmd "$app" logs -f --tail 100
}

# --- 子命令: renew ---
cmd_renew() {
    local app="${1:-}"

    if [[ -n "$app" ]]; then
        log_info "更新 $app 镜像..."
        compose_cmd "$app" pull
        compose_cmd "$app" up -d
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
}

# --- 参数解析 ---
if [[ $# -lt 1 ]]; then
    usage
fi

COMMAND="$1"
shift

case "$COMMAND" in
    up)     cmd_up "$@" ;;
    down)   cmd_down "$@" ;;
    ps)     cmd_ps ;;
    status) cmd_status "$@" ;;
    logs)   cmd_logs "$@" ;;
    renew)  cmd_renew "$@" ;;
    -h|--help) usage ;;
    *)      log_error "未知命令: $COMMAND"; usage ;;
esac
