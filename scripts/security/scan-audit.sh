#!/bin/bash
# ==============================================================================
# 安全审计模块 — 登录审计
# ==============================================================================
# 检查项: failed logins, sudo logs, current sessions
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 security.sh 运行"; exit 1; }

# 检查失败登录
check_failed_logins() {
    local failed_count=0
    if command -v lastb &>/dev/null; then
        failed_count=$(sudo lastb 2>/dev/null | grep -c "^" || echo 0)
        # 减去 header+footer 行
        failed_count=$((failed_count - 2))
        [[ "$failed_count" -lt 0 ]] && failed_count=0
    fi

    if [[ "$failed_count" -gt 0 ]]; then
        print_result "失败登录" "WARN" "${failed_count} 次失败登录尝试 (lastb)"
    else
        print_result "失败登录" "PASS" "无失败登录记录"
    fi
}

# 检查当前登录会话
check_current_sessions() {
    local sessions
    sessions=$(who 2>/dev/null | wc -l)
    local users
    users=$(who 2>/dev/null | awk '{print $1}' | sort -u | tr '\n' ',' | sed 's/,$//')
    [[ -z "$users" ]] && users="无"
    print_result "当前会话" "INFO" "${sessions} 个会话 (${users})"
}

# 检查 sudo 日志
check_sudo_logs() {
    local recent
    recent=$(journalctl -u sudo --since "24 hours ago" --no-pager 2>/dev/null | grep -iE "FAILED|ERROR|COMMAND" | tail -5 || true)
    if [[ -n "$recent" ]]; then
        print_result "Sudo 日志" "INFO" "最近24小时有 sudo 活动"
    else
        print_result "Sudo 日志" "PASS" "最近24小时无 sudo 活动"
    fi
}

# 检查空密码用户
check_empty_passwords() {
    local empty_users
    empty_users=$(sudo awk -F: '($2 == "" || $2 == "!") {print $1}' /etc/shadow 2>/dev/null | grep -v "^root" | tr '\n' ',' || true)
    if [[ -n "$empty_users" ]]; then
        print_result "空密码用户" "CRITICAL" "${empty_users}"
    else
        print_result "空密码用户" "PASS" "无空密码用户（root 除外）"
    fi
}
