#!/bin/bash

# ==============================================================================
# local-ops 系统健康检查脚本（主入口）
# ==============================================================================
# 功能: 检查磁盘、CPU、内存、Docker、服务、孤立包、pacnew 等
# 子模块: scripts/health/check-*.sh
# ==============================================================================

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"

LIB_LOADED=true
QUIET=false
PASS_COUNT=0; WARN_COUNT=0; FAIL_COUNT=0

# Source all health check modules
for module in "$PROJECT_ROOT/scripts/health/"check-*.sh; do
    [[ -f "$module" ]] && source "$module"
done

usage() {
    echo "用法: $0 [选项]"
    echo ""
    echo "选项:"
    echo "  --quiet, -q   仅显示告警和异常项"
    echo "  -h, --help    显示帮助"
    exit 0
}

print_result() {
    local label="$1" status="$2" detail="$3"
    case "$status" in
        PASS)     PASS_COUNT=$((PASS_COUNT+1))
                  [[ "$QUIET" != true ]] && echo -e "  $(printf '%-24s' "$label") ${GREEN}PASS${NC}   $detail" ;;
        WARN)     WARN_COUNT=$((WARN_COUNT+1))
                  echo -e "  $(printf '%-24s' "$label") ${YELLOW}WARN${NC}   $detail" ;;
        FAIL|CRITICAL) FAIL_COUNT=$((FAIL_COUNT+1))
                  echo -e "  $(printf '%-24s' "$label") ${RED}FAIL${NC}   $detail" ;;
        INFO)     PASS_COUNT=$((PASS_COUNT+1))
                  [[ "$QUIET" != true ]] && echo -e "  $(printf '%-24s' "$label") ${BLUE}INFO${NC}   $detail" ;;
    esac
}

# --- 参数解析 ---
while [[ $# -gt 0 ]]; do
    case "$1" in
        --quiet|-q) QUIET=true; shift ;;
        -h|--help)  usage ;;
        *)          echo "未知参数: $1"; exit 1 ;;
    esac
done

# --- 主流程 ---
[[ "$QUIET" != true ]] && {
    echo "========================================"
    echo " $(hostname) 健康检查 ($(date '+%Y-%m-%d %H:%M:%S'))"
    echo "========================================"
    echo ""
}

# 磁盘与存储
check_disk_usage 2>/dev/null || true
check_smart 2>/dev/null || true

# CPU
check_cpu_load 2>/dev/null || true
check_cpu_temp 2>/dev/null || true
check_cpu_freq 2>/dev/null || true

# 内存
check_memory 2>/dev/null || true

# Docker
check_docker_engine 2>/dev/null || true
check_docker_containers 2>/dev/null || true
check_docker_disk 2>/dev/null || true

# 系统服务
check_services 2>/dev/null || true

# 包管理
check_orphans 2>/dev/null || true
check_pacnew 2>/dev/null || true

# --- 内联检查函数（尚未提取到模块的） ---

check_services() {
    local services total=0 active=0
    services=$(yaml_list "critical_services" "$INVENTORY")
    while read -r svc; do
        [[ -z "$svc" ]] && continue
        total=$((total+1))
        if systemctl is-active --quiet "$svc" 2>/dev/null; then
            active=$((active+1))
        else
            echo -e "  $(printf '%-24s' "服务: $svc") ${RED}FAIL${NC}   未运行"
            ((FAIL_COUNT++)) || true
        fi
    done <<< "$services"
    [[ "$active" -eq "$total" ]] && print_result "systemd 服务" "PASS" "${active}/${total} 活跃"
}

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

check_pacnew() {
    local pacnew_count
    pacnew_count=$(find /etc -name '*.pacnew' 2>/dev/null | wc -l)
    if [[ "$pacnew_count" -gt 0 ]]; then
        print_result "Pacnew 文件" "WARN" "${pacnew_count} 个待处理"
    else
        print_result "Pacnew 文件" "PASS" "无待处理文件"
    fi
}

# --- 结果汇总 ---
[[ "$QUIET" != true ]] && { echo ""; echo "========================================"; }
echo -e " 结果: ${GREEN}${PASS_COUNT} 通过${NC}, ${YELLOW}${WARN_COUNT} 警告${NC}, ${RED}${FAIL_COUNT} 异常${NC}"
[[ "$QUIET" != true ]] && echo "========================================"

[[ "$FAIL_COUNT" -gt 0 ]] && exit 1
[[ "$WARN_COUNT" -gt 0 ]] && exit 2
exit 0
