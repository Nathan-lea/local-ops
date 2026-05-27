#!/bin/bash
# ==============================================================================
# local-ops 服务管理脚本
# ==============================================================================
# 功能: 查看/管理 systemd 服务
# 子命令: list, status, enable, disable
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
init_logging "$@"

usage() {
    cat <<EOF
用法: $0 <命令> [服务名]

命令:
  list        列出关键服务和状态
  status      查看 local-ops 所有定时器状态
  log         查看服务日志

  -h, --help  显示帮助
EOF
    exit 0
}

cmd_list() {
    echo ""
    log_info "关键服务状态"
    local services=("docker" "firewalld" "NetworkManager" "sshd")
    printf "  %-20s %-12s %-12s\n" "服务" "启用" "活跃"
    printf "  %-20s %-12s %-12s\n" "----" "----" "----"
    for svc in "${services[@]}"; do
        local enabled active
        systemctl is-enabled "$svc" &>/dev/null && enabled="yes" || enabled="no"
        systemctl is-active "$svc" &>/dev/null && active="yes" || active="no"
        local color_enabled color_active
        [[ "$enabled" == "yes" ]] && color_enabled="${GREEN}yes${NC}" || color_enabled="${RED}no${NC}"
        [[ "$active" == "yes" ]] && color_active="${GREEN}yes${NC}" || color_active="${RED}no${NC}"
        printf "  %-20s %b %-9s %b %-9s\n" "$svc" "$color_enabled" "$active" "$color_active"
    done
}

cmd_status() {
    echo ""
    log_info "local-ops 定时器状态"
    systemctl --user list-timers --no-pager 2>/dev/null | head -20

    echo ""
    log_info "systemd 定时器启用状态"
    for t in local-ops-health local-ops-security local-ops-cleanup local-ops-backup; do
        local enabled
        systemctl --user is-enabled "${t}.timer" &>/dev/null && enabled="已启用" || enabled="未启用"
        echo "  ${t}: ${enabled}"
    done
}

cmd_log() {
    local unit="${1:-local-ops-health}"
    journalctl --user -u "$unit" -n 50 --no-pager 2>/dev/null
}

# --- 参数解析 ---
case "${1:-}" in
    list)   cmd_list ;;
    status) cmd_status ;;
    log)    shift; cmd_log "$@" ;;
    -h|--help) usage ;;
    *)      log_error "未知命令: $1"; usage ;;
esac
