#!/bin/bash

# ==============================================================================
# local-ops 安全扫描脚本（主入口）
# ==============================================================================
# 功能: 检查防火墙、端口暴露、漏洞、文件权限、EOL、审计、rootkit 等
# 子模块: scripts/security/scan-*.sh
# ==============================================================================

set -euo pipefail

#RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

#log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
#log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
#log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
#log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"

LIB_LOADED=true
PASS_COUNT=0; WARN_COUNT=0; CRITICAL_COUNT=0; INFO_COUNT=0

# Source all security modules
for module in "$PROJECT_ROOT/scripts/security/"scan-*.sh; do
    [[ -f "$module" ]] && source "$module"
done

print_result() {
    local label="$1" status="$2" detail="$3"
    case "$status" in
        PASS)     PASS_COUNT=$((PASS_COUNT+1)); echo -e "  $(printf '%-24s' "$label") ${GREEN}PASS${NC}      $detail" ;;
        WARN)     WARN_COUNT=$((WARN_COUNT+1)); echo -e "  $(printf '%-24s' "$label") ${YELLOW}WARN${NC}      $detail" ;;
        CRITICAL) CRITICAL_COUNT=$((CRITICAL_COUNT+1)); echo -e "  $(printf '%-24s' "$label") ${RED}CRITICAL${NC}  $detail" ;;
        INFO)     INFO_COUNT=$((INFO_COUNT+1)); echo -e "  $(printf '%-24s' "$label") ${BLUE}INFO${NC}      $detail" ;;
    esac
}

# --- 内联检查（暂未提取模块） ---

check_vulnerabilities() {
    if command -v arch-audit &>/dev/null; then
        local vuln_count
        vuln_count=$(arch-audit 2>/dev/null | wc -l)
        [[ "$vuln_count" -gt 0 ]] && print_result "软件漏洞" "WARN" "arch-audit 发现 ${vuln_count} 个漏洞" \
                     || print_result "软件漏洞" "PASS" "无已知漏洞"
    else
        print_result "软件漏洞" "INFO" "arch-audit 未安装 (yay -S arch-audit)"
    fi
}

check_file_permissions() {
    local found_issue=false
    while read -r line; do
        [[ -z "$line" ]] && continue
        local path expected_mode
        path=$(echo "$line" | awk '{print $1}')
        expected_mode=$(echo "$line" | awk '{print $2}')
        expanded_path="${path/#\~/$HOME}"
        [[ ! -e "$expanded_path" ]] && continue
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
                found_issue=true ;;
            mysql:8.0*)
                print_result "EOL: ${container_name}" "WARN" "MySQL 8.0 即将停止维护 (${image})"
                found_issue=true ;;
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

# 防火墙与端口
check_firewall_status || true
check_listening_ports || true
check_docker_port_exposure || true

# 漏洞与权限
check_vulnerabilities || true
check_file_permissions || true
check_eol_software || true

# Docker 安全
check_docker_daemon || true

# 审计
check_failed_logins || true
check_current_sessions || true
check_sudo_logs || true
check_empty_passwords || true

echo ""
echo "========================================"
echo -e " 结果: ${GREEN}${PASS_COUNT} 通过${NC}, ${YELLOW}${WARN_COUNT} 警告${NC}, ${RED}${CRITICAL_COUNT} 严重${NC}, ${BLUE}${INFO_COUNT} 信息${NC}"
echo "========================================"

LOG_SUMMARY="${PASS_COUNT}通过 ${WARN_COUNT}警告 ${CRITICAL_COUNT}严重 ${INFO_COUNT}信息"
echo "安全扫描结果: ${PASS_COUNT}通过 ${WARN_COUNT}警告 ${CRITICAL_COUNT}严重 ${INFO_COUNT}信息" | systemd-cat -t local-ops-security -p info 2>/dev/null || true

[[ "$CRITICAL_COUNT" -gt 0 ]] && exit 1
[[ "$WARN_COUNT" -gt 0 ]] && exit 2
exit 0
