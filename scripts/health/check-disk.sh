#!/bin/bash
# ==============================================================================
# 磁盘健康检查模块
# 用法: source 此文件，或独立执行: bash check-disk.sh
# ==============================================================================
# 检查项: 磁盘使用率、SMART 状态 (需 smartctl)
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

# 磁盘使用率检查
check_disk_usage() {
    local warn_pct critical_pct
    warn_pct=$(yaml_get "health_check.disk_warning_percent" "$INVENTORY" 2>/dev/null || echo 85)
    critical_pct=$(yaml_get "health_check.disk_critical_percent" "$INVENTORY" 2>/dev/null || echo 95)

    while read -r line; do
        local mount size used_pct avail
        mount=$(echo "$line" | awk '{print $NF}')
        size=$(echo "$line" | awk '{print $2}')
        used_pct=$(echo "$line" | awk '{print $(NF-1)}' | tr -d '%')
        avail=$(echo "$line" | awk '{print $3}')
        case "$mount" in /sys/*|/proc/*|/dev/*|/run/*|/var/*) continue ;; esac
        [[ "$used_pct" -lt 1 ]] && continue

        if [[ "$used_pct" -ge "$critical_pct" ]]; then
            print_result "磁盘 ($mount)" "FAIL" "${used_pct}% used (${avail} 可用, 阈值 ${critical_pct}%)"
        elif [[ "$used_pct" -ge "$warn_pct" ]]; then
            print_result "磁盘 ($mount)" "WARN" "${used_pct}% used (${avail} 可用, 阈值 ${warn_pct}%)"
        else
            print_result "磁盘 ($mount)" "PASS" "${used_pct}% used (${avail} 可用)"
        fi
    done < <(df -h --output=source,size,avail,pcent,target -x tmpfs -x devtmpfs -x overlay 2>/dev/null | tail -n +2 | grep '^/dev/')
}

# SMART 磁盘健康检查
check_smart() {
    if ! command -v smartctl &>/dev/null; then
        print_result "磁盘 SMART" "INFO" "smartctl 未安装 (sudo pacman -S smartmontools)"
        return
    fi

    local found_issue=false
    while read -r disk; do
        [[ -z "$disk" ]] && continue
        local health
        health=$(sudo smartctl -H "$disk" 2>/dev/null | grep -i "SMART overall-health" | grep -oP "PASSED|FAILED" || echo "")
        if [[ "$health" == "FAILED" ]]; then
            print_result "SMART: $disk" "FAIL" "磁盘健康检查失败"
            found_issue=true
        elif [[ -z "$health" ]]; then
            : # 不支持或不响应
        else
            print_result "SMART: $disk" "PASS" "健康状态通过"
        fi
    done < <(lsblk -ndo NAME,TYPE 2>/dev/null | awk '$2=="disk" {print "/dev/"$1}')
}
