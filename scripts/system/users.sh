#!/bin/bash
# ==============================================================================
# local-ops 用户管理脚本
# ==============================================================================
# 功能: 查看用户、组、登录历史
# 子命令: list, groups, history
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
init_logging "$@"

usage() {
    cat <<EOF
用法: $0 <命令>

命令:
  list        列出本地用户
  groups      列出用户组
  history     显示最近登录历史

  -h, --help  显示帮助
EOF
    exit 0
}

cmd_list() {
    echo ""
    log_info "本地用户"
    printf "  %-20s %-8s %s\n" "用户名" "UID" "Shell"
    printf "  %-20s %-8s %s\n" "----" "---" "-----"
    awk -F: '$3>=1000 && $3!=65534 {printf "  %-20s %-8s %s\n", $1, $3, $7}' /etc/passwd 2>/dev/null
}

cmd_groups() {
    echo ""
    log_info "用户组"
    local user
    user=$(whoami)
    echo "  当前用户: $user"
    echo "  所属组: $(groups "$user" 2>/dev/null | cut -d: -f2)"
    echo ""
    log_info "sudo 组成员"
    getent group wheel 2>/dev/null | cut -d: -f4 | tr ',' '\n' | sed 's/^/  /'
    getent group sudo 2>/dev/null | cut -d: -f4 | tr ',' '\n' | sed 's/^/  /'
}

cmd_history() {
    echo ""
    log_info "最近登录"
    last -10 2>/dev/null

    echo ""
    log_info "最近登录失败"
    sudo lastb -5 2>/dev/null || echo "  无失败记录"
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
case "${1:-}" in
    list)    cmd_list ;;
    groups)  cmd_groups ;;
    history) cmd_history ;;
    -h|--help) usage ;;
    *)       log_error "未知命令: $1"; usage ;;
esac
