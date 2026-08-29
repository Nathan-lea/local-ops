#!/bin/bash
# ==============================================================================
# local-ops 磁盘管理脚本
# ==============================================================================
# 功能: 查看分区/LVM/文件系统信息、SMART 状态
# 子命令: info, smart, ls
# ==============================================================================

set -euo pipefail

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
用法: $0 <命令>

命令:
  info        显示磁盘分区、文件系统、挂载信息
  smart       显示 S.M.A.R.T. 磁盘健康状态
  ls          列出所有磁盘和分区

  -h, --help  显示帮助
EOF
    exit 0
}

cmd_info() {
    echo ""
    log_info "磁盘分区"
    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL 2>/dev/null || lsblk

    echo ""
    log_info "文件系统使用"
    df -h -x tmpfs -x devtmpfs -x overlay 2>/dev/null | grep '^/dev/'

    echo ""
    log_info "挂载选项"
    mount | grep '^/dev/' 2>/dev/null
}

cmd_smart() {
    if ! command -v smartctl &>/dev/null; then
        log_error "smartctl 未安装 (sudo pacman -S smartmontools)"
        LOG_SUMMARY="disk-smart: 缺少 smartctl"
        exit 1
    fi

    local disks
    disks=$(lsblk -ndo NAME,TYPE 2>/dev/null | awk '$2=="disk" {print "/dev/"$1}')
    [[ -z "$disks" ]] && { LOG_SUMMARY="disk-smart: 无磁盘"; log_error "未发现磁盘"; exit 1; }

    while read -r disk; do
        [[ -z "$disk" ]] && continue
        echo ""
        log_info "磁盘: $disk"
        sudo smartctl -H "$disk" 2>/dev/null | grep -E "SMART overall-health|SMART Health Status" || echo "  不支持 SMART"
        echo "  型号: $(sudo smartctl -i "$disk" 2>/dev/null | grep "Device Model" | awk -F: '{print $2}')"
        echo "  序列号: $(sudo smartctl -i "$disk" 2>/dev/null | grep "Serial Number" | awk -F: '{print $2}')"
        local temp
        temp=$(sudo smartctl -A "$disk" 2>/dev/null | grep -i "Temperature_Celsius" | awk '{print $10}')
        [[ -n "$temp" ]] && echo "  温度: ${temp}°C"
    done <<< "$disks"
}

cmd_ls() {
    echo ""
    log_info "磁盘列表"
    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL 2>/dev/null

    echo ""
    log_info "磁盘使用率排行"
    df -h -x tmpfs -x devtmpfs -x overlay 2>/dev/null | grep '^/dev/' | sort -k5 -rn | awk '{print "  " $0}'
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
COMMAND="${1:-}"; [[ $# -gt 0 ]] && shift
LOG_SUMMARY="disk-${COMMAND}"
case "${COMMAND}" in
    info)  cmd_info ;;
    smart) cmd_smart ;;
    ls)    cmd_ls ;;
    -h|--help) usage ;;
    *)     log_error "未知命令: ${COMMAND}"; usage ;;
esac
