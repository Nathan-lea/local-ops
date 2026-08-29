#!/usr/bin/env bash
# ==============================================================================
# local-ops 通用工具库
# 提供颜色、日志、确认、通知等公用函数
# 用法: source 此文件后调用
# ==============================================================================

# --- 颜色常量 ---
NC='\033[0m'
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'

# --- 日志函数 ---
log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
log_step()    { echo -e "${CYAN}[STEP]${NC} $*"; }
log_debug()   { [[ "${DEBUG:-false}" == "true" ]] && echo -e "${MAGENTA}[DEBUG]${NC} $*"; }

# --- 确认提示 ---
# 用法: confirm "要继续吗？" || exit 1
confirm() {
    local prompt="${1:-确认继续？}"
    local default="${2:-n}"
    local yn
    read -rp "$prompt [y/N] " yn
    case "$yn" in
        [yY]|[yY][eE][sS]) return 0 ;;
        *) return 1 ;;
    esac
}

# --- 目录和路径定位 ---
# 在 source 此文件的脚本中调用，设置 SCRIPT_DIR 和 PROJECT_ROOT
init_paths() {
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
PROJECT_ROOT=""
if [[ ! -d "/scripts" && -d "/local-ops/scripts" ]]; then
  PROJECT_ROOT="/local-ops"
fi
INVENTORY="/inventory/local.yaml"
}

# --- 运行时间测量 ---
timer_start() {
    TIMER_START=$(date +%s)
}

timer_end() {
    local elapsed=$(( $(date +%s) - TIMER_START ))
    echo "${elapsed}s"
}

# --- 通知（桌面通知 + stderr） ---
notify() {
    local title="$1" message="$2" urgency="${3:-normal}"
    if command -v notify-send &>/dev/null; then
        notify-send -u "$urgency" "$title" "$message" 2>/dev/null || true
    fi
    echo "[$title] $message" >&2
}

# --- 执行日志记录 ---
# 在每个入口脚本中调用 init_logging，自动在 ops-log/ 下记录执行日志

init_logging() {
    LOG_START_EPOCH=$(date +%s)
    LOG_SCRIPT_NAME="${0##*/}"
    LOG_ARGS="$*"
    LOG_FILE="${PROJECT_ROOT:-.}/ops-log/$(date '+%Y-%m-%d').md"
    LOG_SUMMARY=""
    trap 'log_exec' EXIT
}

log_exec() {
    local exit_code=$?
    local end_time
    end_time=$(date '+%H:%M:%S')
    local elapsed=$(( $(date +%s) - LOG_START_EPOCH ))
    local status
    if [[ "$exit_code" -eq 0 ]]; then
        status="成功"
    else
        status="失败(exit=${exit_code})"
    fi

    if [[ ! -f "$LOG_FILE" ]]; then
        local today
        today=$(date '+%Y-%m-%d')
        {
            echo "# 操作日志 - ${today}"
            echo ""
            echo "| 时间 | 脚本 | 参数 | 耗时 | 状态 | 摘要 |"
            echo "|------|------|------|------|------|------|"
        } > "$LOG_FILE" 2>/dev/null || true
    fi

    echo "| ${end_time} | \`${LOG_SCRIPT_NAME}\` | ${LOG_ARGS:--} | ${elapsed}s | ${status} | ${LOG_SUMMARY:--} |" >> "$LOG_FILE" 2>/dev/null || true
}
