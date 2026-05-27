#!/bin/bash

# ==============================================================================
# local-ops 安全扫描脚本
# ==============================================================================
# 功能: 检查防火墙、端口暴露、漏洞、文件权限、EOL 软件等
# ==============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"

PASS_COUNT=0
WARN_COUNT=0
CRITICAL_COUNT=0
INFO_COUNT=0

print_result() {
    local label="$1" status="$2" detail="$3"
    case "$status" in
        PASS)     echo -e "  $(printf '%-24s' "$label") ${GREEN}PASS${NC}      $detail"; PASS_COUNT=$((PASS_COUNT+1)) ;;
        WARN)     echo -e "  $(printf '%-24s' "$label") ${YELLOW}WARN${NC}      $detail"; WARN_COUNT=$((WARN_COUNT+1)) ;;
        CRITICAL) echo -e "  $(printf '%-24s' "$label") ${RED}CRITICAL${NC}  $detail"; CRITICAL_COUNT=$((CRITICAL_COUNT+1)) ;;
        INFO)     echo -e "  $(printf '%-24s' "$label") ${BLUE}INFO${NC}      $detail"; INFO_COUNT=$((INFO_COUNT+1)) ;;
    esac
}

check_firewall() {
    local fw
    fw=$(yaml_get "security.firewall" "$INVENTORY" 2>/dev/null || echo "firewalld")

    if [[ "$fw" == "firewalld" ]]; then
        if sudo firewall-cmd --state &>/dev/null; then
            local open_ports
            open_ports=$(sudo firewall-cmd --list-ports 2>/dev/null || echo "无法读取")
            print_result "防火墙" "PASS" "firewalld 运行中 (开放端口: ${open_ports:-无})"
        else
            print_result "防火墙" "CRITICAL" "firewalld 未运行"
        fi
    else
        print_result "防火墙" "INFO" "未配置防火墙检查"
    fi
}

check_listening_ports() {
    local found_issue=false
    while read -r line; do
        local proto recv send state pid
        proto=$(echo "$line" | awk '{print $1}')
        recv=$(echo "$line" | awk '{print $5}')
        state=$(echo "$line" | awk '{print $6}')

        local addr port
        addr=$(echo "$recv" | rev | cut -d: -f2- | rev)
        port=$(echo "$recv" | rev | cut -d: -f1 | rev)

        if [[ "$addr" == "0.0.0.0" || "$addr" == "::" || "$addr" == "*" ]]; then
            # 跳过已知安全的端口
            case "$port" in
                1714|1715|1716|1717|1718|1719|1764) continue ;; # KDE Connect
            esac

            local proc_name=""
            proc_name=$(echo "$line" | grep -oP 'users:\(\("\K[^"]+' || echo "unknown")

            if [[ "$proc_name" == "docker-proxy" ]]; then
                # Docker 端口单独在 Docker 检查中报告
                continue
            fi

            print_result "监听地址 ${addr}:${port}" "WARN" "${proc_name:-unknown} 监听在所有接口"
            found_issue=true
        fi
    done < <(ss -tlnp 2>/dev/null | tail -n +2)

    if [[ "$found_issue" == false ]]; then
        print_result "监听地址" "PASS" "无非预期全局监听"
    fi
}

check_docker_ports() {
    local found_issue=false
    while read -r container_name; do
        [[ -z "$container_name" ]] && continue
        local host_ports
        host_ports=$(docker port "$container_name" 2>/dev/null || true)
        [[ -z "$host_ports" ]] && continue

        while read -r port_line; do
            [[ -z "$port_line" ]] && continue
            local host_ip
            host_ip=$(echo "$port_line" | grep -oP '\d+.\d+.\d+.\d+' | head -1)
            if [[ "$host_ip" == "0.0.0.0" ]]; then
                local container_port
                container_port=$(echo "$port_line" | cut -d/ -f1 | awk -F: '{print $NF}')
                print_result "Docker: ${container_name}" "CRITICAL" "0.0.0.0:${container_port} → 建议 127.0.0.1:${container_port}"
                found_issue=true
            fi
        done <<< "$host_ports"
    done < <(docker ps --format '{{.Names}}' 2>/dev/null)

    if [[ "$found_issue" == false ]]; then
        print_result "Docker 端口暴露" "PASS" "所有容器仅绑定 localhost"
    fi
}

check_vulnerabilities() {
    if command -v arch-audit &>/dev/null; then
        local vuln_count
        vuln_count=$(arch-audit 2>/dev/null | wc -l)
        if [[ "$vuln_count" -gt 0 ]]; then
            print_result "软件漏洞" "WARN" "arch-audit 发现 ${vuln_count} 个漏洞"
        else
            print_result "软件漏洞" "PASS" "无已知漏洞"
        fi
    else
        print_result "软件漏洞" "INFO" "arch-audit 未安装, 跳过 (安装: yay -S arch-audit)"
    fi
}

check_file_permissions() {
    local found_issue=false
    while read -r line; do
        [[ -z "$line" ]] && continue
        local path expected_mode
        path=$(echo "$line" | awk '{print $1}')
        expected_mode=$(echo "$line" | awk '{print $2}')

        # 展开 ~
        eval expanded_path="$path"

        if [[ ! -e "$expanded_path" ]]; then
            continue
        fi

        local actual_mode
        actual_mode=$(stat -c '%a' "$expanded_path" 2>/dev/null || echo "unknown")

        if [[ "$actual_mode" != "$expected_mode" ]]; then
            print_result "权限: $path" "WARN" "实际 ${actual_mode}, 期望 ${expected_mode}"
            found_issue=true
        fi
    done < <(python3 -c "
import yaml
d = yaml.safe_load(open('$INVENTORY'))
for item in d.get('security', {}).get('sensitive_paths', []):
    print(f\"{item['path']} {item['expected_mode']}\")
" 2>/dev/null)

    if [[ "$found_issue" == false ]]; then
        print_result "敏感文件权限" "PASS" "所有文件权限正确"
    fi
}

check_eol_software() {
    local found_issue=false
    while read -r container_name; do
        [[ -z "$container_name" ]] && continue
        local image
        image=$(docker inspect --format '{{.Config.Image}}' "$container_name" 2>/dev/null || echo "")

        case "$image" in
            mysql:5.6*|mysql:5.5*|mysql:5.7*)
                print_result "EOL: ${container_name}" "CRITICAL" "MySQL 5.x 已停止维护 (${image})"
                found_issue=true
                ;;
            mysql:8.0*)
                # 8.0 still supported but approaching EOL
                print_result "EOL: ${container_name}" "WARN" "MySQL 8.0 即将停止维护 (${image})"
                found_issue=true
                ;;
        esac
    done < <(docker ps --format '{{.Names}}' 2>/dev/null)

    if [[ "$found_issue" == false ]]; then
        print_result "EOL 软件" "PASS" "无过期软件版本"
    fi
}

# --- 主流程 ---

echo "========================================"
echo " $(hostname) 安全扫描 ($(date '+%Y-%m-%d %H:%M:%S'))"
echo "========================================"
echo ""

check_firewall
check_listening_ports
check_docker_ports
check_vulnerabilities
check_file_permissions
check_eol_software

echo ""
echo "========================================"
echo -e " 结果: ${GREEN}${PASS_COUNT} 通过${NC}, ${YELLOW}${WARN_COUNT} 警告${NC}, ${RED}${CRITICAL_COUNT} 严重${NC}, ${BLUE}${INFO_COUNT} 信息${NC}"
echo "========================================"

if [[ "$CRITICAL_COUNT" -gt 0 ]]; then
    exit 1
elif [[ "$WARN_COUNT" -gt 0 ]]; then
    exit 2
fi
exit 0
