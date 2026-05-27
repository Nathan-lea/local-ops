#!/bin/bash
# ==============================================================================
# 孤立包检查模块
# ==============================================================================
# 检查项: 孤立包数量（阈值在 inventory 中配置）
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

check_orphans() {
    local max_threshold
    max_threshold=$(yaml_get "health_check.max_orphan_packages" "$INVENTORY" 2>/dev/null || echo 20)
    local orphan_count
    orphan_count=$(pacman -Qdt 2>/dev/null | wc -l || echo 0)
    if [[ "$orphan_count" -gt "$max_threshold" ]]; then
        print_result "孤立软件包" "WARN" "${orphan_count} 个 (阈值 ${max_threshold})"
    else
        print_result "孤立软件包" "PASS" "${orphan_count} 个"
    fi
}
