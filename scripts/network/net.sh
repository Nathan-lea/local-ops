#!/bin/bash
# ==============================================================================
# local-ops 网络管理脚本
# ==============================================================================
# 功能: 网络连通性检查、DNS 查询、接口信息
# 子命令: info, ping, dns, speed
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
  info        显示网络接口和 IP 信息
  ping        测试关键连通性
  dns         检查 DNS 解析
  speed       测速（需安装 speedtest-cli）

  -h, --help  显示帮助
EOF
    exit 0
}

cmd_info() {
    echo ""
    log_info "网络接口"
    ip -br addr 2>/dev/null || ifconfig

    echo ""
    log_info "路由表"
    ip route 2>/dev/null | head -10

    echo ""
    log_info "DNS 配置"
    resolvectl status 2>/dev/null | grep -E "DNS Servers|DNS Domain|Link " || cat /etc/resolv.conf 2>/dev/null
}

cmd_ping() {
    local targets=("1.1.1.1" "8.8.8.8" "baidu.com" "google.com")
    echo ""
    log_info "连通性测试"

    for target in "${targets[@]}"; do
        local result
        if ping -c 2 -W 3 "$target" &>/dev/null; then
            local rtt
            rtt=$(ping -c 1 -W 3 "$target" 2>/dev/null | grep -oP 'time=\K[\d.]+' || echo "?")
            print_result "PASS" "$target" "${rtt}ms"
        else
            print_result "FAIL" "$target" "不可达"
        fi
    done
}

print_result() {
    local status="$1" target="$2" detail="$3"
    case "$status" in
        PASS) echo -e "  ${GREEN}PASS${NC}    ${target}: ${detail}" ;;
        FAIL) echo -e "  ${RED}FAIL${NC}    ${target}: ${detail}" ;;
    esac
}

cmd_dns() {
    local targets=("baidu.com" "google.com" "github.com")
    echo ""
    log_info "DNS 解析检查"

    for target in "${targets[@]}"; do
        local ip
        ip=$(dig +short "$target" 2>/dev/null | head -1 || host "$target" 2>/dev/null | head -1 || nslookup "$target" 2>/dev/null | grep Address | tail -1)
        if [[ -n "$ip" ]]; then
            print_result "PASS" "$target" "$ip"
        else
            print_result "FAIL" "$target" "解析失败"
        fi
    done
}

cmd_speed() {
    if command -v speedtest-cli &>/dev/null; then
        log_info "运行网速测试..."
        speedtest-cli --simple 2>/dev/null || speedtest-cli 2>/dev/null | head -10 || log_warn "speedtest 执行失败"
    else
        log_error "speedtest-cli 未安装 (sudo pacman -S speedtest-cli)"
        exit 1
    fi
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
case "${1:-}" in
    info)  cmd_info ;;
    ping)  cmd_ping ;;
    dns)   cmd_dns ;;
    speed) cmd_speed ;;
    -h|--help) usage ;;
    *)     log_error "未知命令: $1"; usage ;;
esac
