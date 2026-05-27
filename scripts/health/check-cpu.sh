#!/bin/bash
# ==============================================================================
# CPU 健康检查模块
# 用法: source 此文件，或独立执行: bash check-cpu.sh
# ==============================================================================
# 检查项: CPU 负载、温度、频率缩放
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

# CPU 负载检查
check_cpu_load() {
    local load load_1 load_5 load_15 cores
    read -r load_1 load_5 load_15 _ < /proc/loadavg
    cores=$(nproc)
    local threshold=$((cores * 2))

    if awk "BEGIN {exit !($load_1 > $threshold)}"; then
        print_result "CPU 负载" "WARN" "1min=${load_1} (${cores}核, 阈值${threshold})"
    else
        print_result "CPU 负载" "PASS" "1min=${load_1}, 5min=${load_5}, 15min=${load_15} (${cores}核)"
    fi
}

# CPU 温度检查
check_cpu_temp() {
    local warn_temp critical_temp
    warn_temp=$(yaml_get "monitoring.cpu_temp_warn" "$INVENTORY" 2>/dev/null || echo 80)
    critical_temp=$(yaml_get "monitoring.cpu_temp_critical" "$INVENTORY" 2>/dev/null || echo 95)

    local temp=""
    if [[ -f /sys/class/thermal/thermal_zone0/temp ]]; then
        temp=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)
        temp=$((temp / 1000))
    fi

    if [[ -z "$temp" || "$temp" -eq 0 ]]; then
        print_result "CPU 温度" "INFO" "不可用"
        return
    fi

    if [[ "$temp" -ge "$critical_temp" ]]; then
        print_result "CPU 温度" "FAIL" "${temp}°C (阈值 ${critical_temp}°C)"
    elif [[ "$temp" -ge "$warn_temp" ]]; then
        print_result "CPU 温度" "WARN" "${temp}°C (阈值 ${warn_temp}°C)"
    else
        print_result "CPU 温度" "PASS" "${temp}°C"
    fi
}

# CPU 频率检查
check_cpu_freq() {
    local freq total=0 count=0
    for cpu in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq; do
        if [[ -f "$cpu" ]]; then
            freq=$(cat "$cpu" 2>/dev/null)
            total=$((total + freq))
            count=$((count + 1))
        fi
    done

    if [[ "$count" -eq 0 ]]; then
        print_result "CPU 频率" "INFO" "cpufreq 不可用"
        return
    fi

    local avg_mhz=$((total / count / 1000))
    print_result "CPU 频率" "PASS" "平均 ${avg_mhz}MHz (${count} 核)"
}
