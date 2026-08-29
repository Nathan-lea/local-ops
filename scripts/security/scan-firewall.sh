#!/bin/bash
# ==============================================================================
# 安全模块 — 防火墙检查
# ==============================================================================
# 检查项: firewalld 状态、开放端口、规则概览
# ==============================================================================

[[ -z "${LIB_LOADED:-}" ]] && { echo "请通过 security.sh 运行"; exit 1; }

# 检查防火墙状态
check_firewall_status() {
    local fw
    fw=$(yaml_get "security.firewall" "$INVENTORY" 2>/dev/null || echo "firewalld")

    if [[ "$fw" == "firewalld" ]]; then
        if sudo firewall-cmd --state &>/dev/null; then
            local open_ports
            open_ports=$(sudo firewall-cmd --list-ports 2>/dev/null || echo "无")
            local services
            services=$(sudo firewall-cmd --list-services 2>/dev/null | tr '\n' ' ' || echo "无")
            print_result "防火墙" "PASS" "firewalld 运行中 (端口: ${open_ports}, 服务: ${services})"
        else
            print_result "防火墙" "CRITICAL" "firewalld 未运行"
        fi
    else
        print_result "防火墙" "INFO" "未配置防火墙检查"
    fi
}

# 检查开放端口和监听
check_listening_ports() {
    local found_issue=false
    while read -r line; do
        [[ -z "$line" ]] && continue
        local proto recv addr port
        proto=$(echo "$line" | awk '{print $1}')
        recv=$(echo "$line" | awk '{print $5}')
        addr=$(echo "$recv" | rev | cut -d: -f2- | rev)
        port=$(echo "$recv" | rev | cut -d: -f1 | rev)

        # 跳过 KDE Connect 端口
        case "$port" in 1714|1715|1716|1717|1718|1719|1764) continue ;; esac

        if [[ "$addr" == "0.0.0.0" || "$addr" == "::" || "$addr" == "*" ]]; then
            local proc_name
            proc_name=$(echo "$line" | grep -oP 'users:\(\("\K[^"]+' || echo "unknown")
            [[ "$proc_name" == "docker-proxy" ]] && continue
            print_result "监听 ${addr}:${port}" "WARN" "${proc_name} 监听在所有接口"
            found_issue=true
        fi
    done < <(ss -tlnp 2>/dev/null | tail -n +2)

    if [[ "$found_issue" == false ]]; then
        print_result "监听地址" "PASS" "无非预期全局监听"
    fi
}
