#!/bin/bash

# ==============================================================================
# local-ops 系统健康检查脚本
# ==============================================================================
# 功能: 检查磁盘、内存、Docker、服务、孤立包、pacnew 文件等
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

QUIET=false
PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

usage() {
    echo "用法: $0 [选项]"
    echo ""
    echo "选项:"
    echo "  --quiet, -q   仅显示汇总行"
    echo "  -h, --help    显示帮助"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --quiet|-q) QUIET=true; shift ;;
        -h|--help)  usage ;;
        *)          echo "未知参数: $1"; exit 1 ;;
    esac
done

# --- 辅助函数 ---
print_result() {
    local label="$1" status="$2" detail="$3"
    if [[ "$QUIET" == true && "$status" != "FAIL" && "$status" != "WARN" ]]; then
        return
    fi
    case "$status" in
        PASS)  echo -e "  $(printf '%-24s' "$label") ${GREEN}PASS${NC}   $detail"; PASS_COUNT=$((PASS_COUNT+1)) ;;
        WARN)  echo -e "  $(printf '%-24s' "$label") ${YELLOW}WARN${NC}   $detail"; WARN_COUNT=$((WARN_COUNT+1)) ;;
        FAIL)  echo -e "  $(printf '%-24s' "$label") ${RED}FAIL${NC}   $detail"; FAIL_COUNT=$((FAIL_COUNT+1)) ;;
    esac
}

# --- 检查函数 ---

check_disk() {
    local warn_pct critical_pct
    warn_pct=$(yaml_get "health_check.disk_warning_percent" "$INVENTORY" 2>/dev/null || echo 85)
    critical_pct=$(yaml_get "health_check.disk_critical_percent" "$INVENTORY" 2>/dev/null || echo 95)

    while read -r line; do
        local mount size used_pct avail
        mount=$(echo "$line" | awk '{print $NF}')
        size=$(echo "$line" | awk '{print $2}')
        used_pct=$(echo "$line" | awk '{print $(NF-1)}' | tr -d '%')
        avail=$(echo "$line" | awk '{print $3}')

        # 跳过虚拟文件系统
        case "$mount" in
            /sys/*|/proc/*|/dev/*|/run/*|/var/*) continue ;;
        esac
        # 跳过极小分区
        [[ "$used_pct" -lt 1 ]] && continue

        if [[ "$used_pct" -ge "$critical_pct" ]]; then
            print_result "磁盘 ($mount)" "FAIL" "${used_pct}% used (${avail} 可用, 阈值 ${critical_pct}%)"
        elif [[ "$used_pct" -ge "$warn_pct" ]]; then
            print_result "磁盘 ($mount)" "WARN" "${used_pct}% used (${avail} 可用, 阈值 ${warn_pct}%)"
        else
            print_result "磁盘 ($mount)" "PASS" "${used_pct}% used (${avail} 可用)"
        fi
    done < <(df -h --output=source,size,avail,pcent,target -x tmpfs -x devtmpfs -x overlay 2>/dev/null | tail -n +2 | grep '^/dev/')
}

check_memory() {
    local warn_pct critical_pct
    warn_pct=$(yaml_get "health_check.memory_warning_percent" "$INVENTORY" 2>/dev/null || echo 85)
    critical_pct=$(yaml_get "health_check.memory_critical_percent" "$INVENTORY" 2>/dev/null || echo 95)

    local total available
    total=$(awk '/^MemTotal:/ {printf "%.0f", $2/1024}' /proc/meminfo)
    available=$(awk '/^MemAvailable:/ {printf "%.0f", $2/1024}' /proc/meminfo)
    local used=$((total - available))
    local used_pct=$((used * 100 / total))

    if [[ "$used_pct" -ge "$critical_pct" ]]; then
        print_result "内存" "FAIL" "${used_pct}% used (${available}MB 可用, 阈值 ${critical_pct}%)"
    elif [[ "$used_pct" -ge "$warn_pct" ]]; then
        print_result "内存" "WARN" "${used_pct}% used (${available}MB 可用, 阈值 ${warn_pct}%)"
    else
        print_result "内存" "PASS" "${used_pct}% used, ${available}MB 可用"
    fi

    # 交换空间提示
    local swap_total
    swap_total=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo)
    if [[ "$swap_total" -eq 0 ]]; then
        print_result "交换空间" "WARN" "未配置交换空间"
    fi
}

check_docker() {
    local declared_names running_count=0 mismatch=0
    declared_names=$(yaml_list_objects "docker_apps" "name" "$INVENTORY")

    if [[ -z "$declared_names" ]]; then
        print_result "Docker 容器" "PASS" "无声明应用"
        return
    fi

    local total=0
    while read -r name; do
        [[ -z "$name" ]] && continue
        total=$((total+1))
        local enabled
        enabled=$(python3 -c "
import yaml
d = yaml.safe_load(open('$INVENTORY'))
for app in d['docker_apps']:
    if app['name'] == '$name':
        print('true' if app.get('enabled', False) else 'false')
        break
" 2>/dev/null)

        local is_running=false
        if docker ps --filter "name=^${name}$" --format '{{.Names}}' 2>/dev/null | grep -q "^${name}$"; then
            is_running=true
            running_count=$((running_count+1))
        fi

        if [[ "$enabled" == "true" && "$is_running" == "false" ]]; then
            echo -e "  $(printf '%-24s' "Docker: $name") ${RED}FAIL${NC}   应运行但未运行"
            ((mismatch++)) || true
            FAIL_COUNT=$((FAIL_COUNT+1))
        elif [[ "$enabled" == "false" && "$is_running" == "true" ]]; then
            echo -e "  $(printf '%-24s' "Docker: $name") ${YELLOW}WARN${NC}   已停止声明但仍在运行"
            mismatch=$((mismatch+1))
            WARN_COUNT=$((WARN_COUNT+1))
        fi
    done <<< "$declared_names"

    if [[ "$mismatch" -eq 0 ]]; then
        print_result "Docker 容器" "PASS" "${running_count}/${total} 运行中, 状态匹配"
    fi
}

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
            ((FAIL_COUNT++))
        fi
    done <<< "$services"

    if [[ "$active" -eq "$total" ]]; then
        print_result "systemd 服务" "PASS" "${active}/${total} 活跃"
    fi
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

# --- 主流程 ---

if [[ "$QUIET" != true ]]; then
    echo "========================================"
    echo " $(hostname) 健康检查 ($(date '+%Y-%m-%d %H:%M:%S'))"
    echo "========================================"
    echo ""
fi

check_disk
check_memory
check_docker
check_services
check_orphans
check_pacnew

if [[ "$QUIET" != true ]]; then
    echo ""
    echo "========================================"
fi

echo -e " 结果: ${GREEN}${PASS_COUNT} 通过${NC}, ${YELLOW}${WARN_COUNT} 警告${NC}, ${RED}${FAIL_COUNT} 异常${NC}"

if [[ "$QUIET" != true ]]; then
    echo "========================================"
fi

if [[ "$FAIL_COUNT" -gt 0 ]]; then
    exit 1
elif [[ "$WARN_COUNT" -gt 0 ]]; then
    exit 2
fi
exit 0
