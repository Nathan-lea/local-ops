#!/bin/bash
# ==============================================================================
# local-ops 内核管理脚本
# ==============================================================================
# 功能: 查看/管理内核参数、模块、引导配置
# 子命令: info, params, modules, grub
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
  info        显示当前内核版本和系统信息
  params      查看 sysctl 参数
  modules     查看已加载内核模块
  grub        查看 GRUB 配置

  -h, --help  显示帮助
EOF
    exit 0
}

cmd_info() {
    echo ""
    log_info "内核信息"
    echo "  版本: $(uname -r)"
    echo "  架构: $(uname -m)"
    echo "  启动参数: $(cat /proc/cmdline 2>/dev/null)"
    echo "  运行时间: $(uptime -p 2>/dev/null | sed 's/up //')"
}

cmd_params() {
    echo ""
    log_info "关键 sysctl 参数"
    local params=(
        "net.ipv4.ip_forward"
        "net.ipv6.conf.all.disable_ipv6"
        "kernel.hostname"
        "vm.swappiness"
        "fs.file-max"
    )
    for p in "${params[@]}"; do
        local val
        val=$(sysctl -n "$p" 2>/dev/null || echo "不可用")
        echo "  ${p} = ${val}"
    done
}

cmd_modules() {
    echo ""
    log_info "已加载模块 (前20)"
    lsmod 2>/dev/null | head -21 | column -t

    echo ""
    log_info "模块计数"
    echo "  $(lsmod 2>/dev/null | wc -l | tail -1) 个模块"
}

cmd_grub() {
    echo ""
    log_info "GRUB 配置"
    if [[ -f /etc/default/grub ]]; then
        grep -E "^GRUB_" /etc/default/grub 2>/dev/null | sed 's/^/  /'
    else
        log_warn "未找到 /etc/default/grub"
    fi
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
case "${1:-}" in
    info)    cmd_info ;;
    params)  cmd_params ;;
    modules) cmd_modules ;;
    grub)    cmd_grub ;;
    -h|--help) usage ;;
    *)       log_error "未知命令: $1"; usage ;;
esac
