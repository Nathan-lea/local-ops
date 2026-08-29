#!/bin/bash
# ==============================================================================
# 关键 systemd 服务检查模块
# 检查项: inventory 中 critical_services 定义的服务是否运行
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

check_services() {
    local services total=0 active=0
    services=$(yaml_list "critical_services" "$INVENTORY")

    if [[ -z "$services" ]]; then
        print_result "systemd 服务" "PASS" "未配置检查项"
        return
    fi

    while read -r svc; do
        [[ -z "$svc" ]] && continue
        total=$((total + 1))
        if systemctl is-active --quiet "$svc" 2>/dev/null; then
            active=$((active + 1))
        else
            print_result "服务: $svc" "FAIL" "未运行"
        fi
    done <<< "$services"

    if [[ "$active" -eq "$total" ]]; then
        print_result "systemd 服务" "PASS" "${active}/${total} 活跃"
    fi
}
