#!/bin/bash
# ==============================================================================
# local-ops 告警通知脚本
# ==============================================================================
# 功能: 通过多种渠道发送告警通知
# 子命令: desktop, journal
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
init_logging "$@"

usage() {
    cat <<EOF
用法: $0 <命令> [消息]

命令:
  desktop <消息>  发送桌面通知
  journal <消息>  写入 systemd journal

  -h, --help      显示帮助
EOF
    exit 0
}

cmd_desktop() {
    local message="${1:-无消息}"
    if command -v notify-send &>/dev/null; then
        notify-send -u normal "local-ops" "$message"
        log_info "桌面通知已发送"
    else
        log_warn "notify-send 不可用 (libnotify 未安装)"
    fi
}

cmd_journal() {
    local message="${1:-无消息}"
    echo "local-ops: $message" | systemd-cat -p info -t local-ops 2>/dev/null && \
        log_info "已写入 journal" || log_warn "写入 journal 失败"
}

# --- 参数解析 ---
case "${1:-}" in
    desktop) shift; cmd_desktop "$@" ;;
    journal) shift; cmd_journal "$@" ;;
    -h|--help) usage ;;
    *)        log_error "未知命令: $1"; usage ;;
esac
