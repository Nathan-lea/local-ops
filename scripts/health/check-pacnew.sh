#!/bin/bash
# ==============================================================================
# Pacnew 文件检查模块
# ==============================================================================
# 检查项: /etc 下是否存在 *.pacnew 文件
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 health.sh 运行"; exit 1; }

check_pacnew() {
    local pacnew_count
    pacnew_count=$(find /etc -name '*.pacnew' 2>/dev/null | wc -l)
    if [[ "$pacnew_count" -gt 0 ]]; then
        print_result "Pacnew 文件" "WARN" "${pacnew_count} 个待处理"
    else
        print_result "Pacnew 文件" "PASS" "无待处理文件"
    fi
}
