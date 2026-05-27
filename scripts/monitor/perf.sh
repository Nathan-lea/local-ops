#!/bin/bash
# ==============================================================================
# local-ops 性能数据采集脚本
# ==============================================================================
# 功能: 采集系统性能指标 (CPU/内存/磁盘/网络)
# 子命令: quick, full, trend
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
  quick       快速采集核心指标
  full        完整采集（含 IO 和网络统计）
  trend       趋势数据（连续采集 N 次）

  -h, --help  显示帮助
EOF
    exit 0
}

cmd_quick() {
    echo ""
    log_info "=== CPU ==="
    local load
    load=$(uptime | grep -oP 'load average:.*' | cut -d: -f2)
    echo "  负载:${load}"
    echo "  使用率: $(top -bn1 | grep 'Cpu(s)' | awk '{print $2}')%"

    echo ""
    log_info "=== 内存 ==="
    free -h | awk '/^Mem:/ {printf "  总/用/余: %s / %s / %s\n", $2, $3, $4}'
    free -h | awk '/^Swap:/ {printf "  交换分区: 总 %s 已用 %s\n", $2, $3}'

    echo ""
    log_info "=== 磁盘 ==="
    df -h / /home 2>/dev/null | tail -n+2 | awk '{printf "  %s: %s/%s (%s)\n", $6, $3, $2, $5}'
}

cmd_full() {
    cmd_quick

    echo ""
    log_info "=== 磁盘 IO ==="
    iostat -x 1 2 2>/dev/null | tail -10 || echo "  sysstat 未安装"

    echo ""
    log_info "=== 网络流量 ==="
    local ifaces
    ifaces=$(ls /sys/class/net/ 2>/dev/null | grep -v lo)
    for iface in $ifaces; do
        local rx tx
        rx=$(cat "/sys/class/net/$iface/statistics/rx_bytes" 2>/dev/null || echo 0)
        tx=$(cat "/sys/class/net/$iface/statistics/tx_bytes" 2>/dev/null || echo 0)
        printf "  %-10s RX: %s bytes, TX: %s bytes\n" "$iface" "$rx" "$tx"
    done

    echo ""
    log_info "=== TOP 进程 (按 CPU) ==="
    ps aux --sort=-%cpu 2>/dev/null | head -6 | awk '{printf "  %-20s %-5s %s%%\n", $11, $2, $3}'

    echo ""
    log_info "=== TOP 进程 (按内存) ==="
    ps aux --sort=-%mem 2>/dev/null | head -6 | awk '{printf "  %-20s %-5s %s%%\n", $11, $2, $4}'
}

cmd_trend() {
    local count=${1:-5}
    local interval=${2:-2}
    log_info "趋势采集: ${count} 次, 间隔 ${interval}s"
    echo ""

    for i in $(seq 1 "$count"); do
        local load cpu mem
        load=$(uptime | grep -oP 'load average:.*' | cut -d: -f2 | xargs)
        cpu=$(top -bn1 | grep 'Cpu(s)' | awk '{print $2}')
        mem=$(free | awk '/^Mem:/ {printf "%.1f", $3/$2 * 100}')
        printf "  #%d  负载:%s   CPU:%.1f%%   MEM:%.1f%%\n" "$i" "$load" "$cpu" "$mem"
        [[ $i -lt $count ]] && sleep "$interval"
    done
}

# --- 参数解析 ---
case "${1:-}" in
    quick)  cmd_quick ;;
    full)   cmd_full ;;
    trend)  shift; cmd_trend "$@" ;;
    -h|--help) usage ;;
    *)      log_error "未知命令: $1"; usage ;;
esac
