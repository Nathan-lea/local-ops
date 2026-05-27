#!/bin/bash
# ==============================================================================
# 内存健康检查模块
# 用法: source 此文件，或独立执行: bash check-mem.sh
# ==============================================================================
# 检查项: 内存使用率、交换空间
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

# 内存使用率检查
check_memory() {
    local warn_pct critical_pct
    warn_pct=$(yaml_get "health_check.memory_warning_percent" "$INVENTORY" 2>/dev/null || echo 85)
    critical_pct=$(yaml_get "health_check.memory_critical_percent" "$INVENTORY" 2>/dev/null || echo 95)

    local total available
    total=$(awk '/^MemTotal:/ {printf "%.0f", $2/1024}' /proc/meminfo)
    available=$(awk '/^MemAvailable:/ {printf "%.0f", $2/1024}' /proc/meminfo)
    local used=$((total - available))
    local used_pct=$((used * 100 / total))

    if [[ "$used_pct" -ge "$critical_pct" ]]; then
        print_result "内存" "FAIL" "${used_pct}% used (${available}MB 可用, 阈值 ${critical_pct}%)"
    elif [[ "$used_pct" -ge "$warn_pct" ]]; then
        print_result "内存" "WARN" "${used_pct}% used (${available}MB 可用, 阈值 ${warn_pct}%)"
    else
        print_result "内存" "PASS" "${used_pct}% used, ${available}MB 可用"
    fi

    local swap_total
    swap_total=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo)
    if [[ "$swap_total" -eq 0 ]]; then
        print_result "交换空间" "WARN" "未配置交换空间"
    fi
}
