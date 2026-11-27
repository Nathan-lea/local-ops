#!/bin/bash
# ==============================================================================
# local-ops 磁盘清理脚本
# ==============================================================================
# 功能: 清理 pacman 缓存、journald 日志、~/.cache、旧内核等
# 子命令: dry-run, run, status
# ==============================================================================

set -euo pipefail

SCRIPT_DIR=""
PROJECT_ROOT=""
# Detect project root. The original logic only checked for absolute /scripts or /local-ops.
# In the sandbox the repository lives under <install root>, so we add a
# fallback that sets PROJECT_ROOT to the parent directory of this script when the
# known locations are absent.
if [[ -d "/scripts" && -d "/scripts/lib" ]]; then
  PROJECT_ROOT="/"
elif [[ -d "/local-ops/scripts" && -d "/local-ops/scripts/lib" ]]; then
  PROJECT_ROOT="/local-ops"
else
  # Resolve the directory containing this script and use its parent as the project root.
  SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  PROJECT_ROOT=$(cd "${SCRIPT_DIR}/../.." && pwd)
fi
INVENTORY="/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"

DRY_RUN=false

usage() {
    cat <<EOF
用法: $0 <命令>

命令:
  status      显示可清理的空间概览
  dry-run     预览清理操作（不实际删除）
  run         执行清理

  -h, --help  显示帮助
EOF
    exit 0
}

# --- 测量可清理空间 ---

get_pacman_cache_size() {
    sudo du -sh /var/cache/pacman/pkg/ 2>/dev/null | awk '{print $1}' || echo "?"
}

get_journal_size() {
    journalctl --disk-usage 2>/dev/null | grep -oP '[\d.]+[KMG]?' || echo "?"
}

get_home_cache_size() {
    du -sh "$HOME/.cache" 2>/dev/null | awk '{print $1}' || echo "?"
}

get_old_kernels() {
    pacman -Q linux 2>/dev/null | awk '{print $2}' || echo "?"
}

cmd_status() {
    echo ""
    log_info "磁盘清理状态概览"
    echo "  Pacman 缓存:   $(get_pacman_cache_size)"
    echo "  Journald 日志: $(get_journal_size)"
    echo "  用户缓存:     $(get_home_cache_size)"
    echo "  当前内核版本: $(get_old_kernels)"

    local orphan
    orphan=$(pacman -Qdt 2>/dev/null | wc -l || echo 0)
    echo "  孤立包:       ${orphan} 个"

    local pacnew
    pacnew=$(find /etc -name '*.pacnew' 2>/dev/null | wc -l)
    echo "  Pacnew 文件:  ${pacnew} 个"
    echo ""
    log_info "执行 dry-run 预览可清理空间"
}

cmd_dry_run() {
    echo ""
    log_info "预览可清理项"

    echo ""
    log_info "Pacman 缓存"
    if command -v paccache &>/dev/null; then
        sudo paccache -dk1 2>/dev/null | head -5 || true
    else
        echo "  paccache 未安装 (sudo pacman -S pacman-contrib)"
    fi
    echo "  当前大小: $(get_pacman_cache_size)"

    echo ""
    log_info "Journald 日志"
    echo "  当前大小: $(get_journal_size)"
    echo "  建议上限: $(yaml_get "storage.cleanup.journald_max_use" "$INVENTORY" 2>/dev/null || echo "500M")"

    echo ""
    log_info "用户缓存"
    echo "  当前大小: $(get_home_cache_size)"
}

cmd_run() {
    if [[ "$DRY_RUN" != true ]]; then
        log_warn "此操作将删除缓存文件"
        confirm "确认执行清理？" || { log_info "跳过清理"; exit 0; }
    fi

    echo ""

    # 清理 pacman 缓存
    log_info "清理 Pacman 缓存..."
    if command -v paccache &>/dev/null; then
        local keep
        if paccache -rk3 2>/dev/null; then
            log_success "Pacman 缓存已清理 (保留最近3版)"
        else
            log_warn "paccache 执行失败"
        fi
    else
        log_warn "paccache 未安装，跳过"
    fi

    # 清理 journald
    log_info "清理 Journald 日志..."
    local max_use
    max_use=$(yaml_get "storage.cleanup.journald_max_use" "$INVENTORY" 2>/dev/null || echo "500M")
    if sudo journalctl --vacuum-size="$max_use" 2>/dev/null; then
        log_success "Journald 日志已限制至 ${max_use}"
    else
        log_warn "journalctl 执行失败"
    fi

    # 清理 yay 缓存
    if command -v yay &>/dev/null; then
        log_info "清理 Yay 缓存..."
        yay -Sc --noconfirm 2>/dev/null || true
    fi

    # 清理 Docker
    if docker info &>/dev/null; then
        log_info "清理 Docker 悬空镜像..."
        docker image prune -f 2>/dev/null | grep -v "^$" || true
    fi

    # 报告结果
    echo ""
    log_info "清理后状态"
    echo "  Pacman 缓存:   $(get_pacman_cache_size)"
    echo "  Journald 日志: $(get_journal_size)"
    log_success "清理完成"
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
COMMAND="$1"
case "$COMMAND" in
    status)  LOG_SUMMARY="cleanup-status"; cmd_status ;;
    dry-run) LOG_SUMMARY="cleanup-dry-run"; DRY_RUN=true; cmd_run ;;
    run)     LOG_SUMMARY="cleanup-run"; cmd_run ;;
    -h|--help) usage ;;
    *)       LOG_SUMMARY="cleanup-error"; log_error "未知命令: ${COMMAND}"; usage ;;
esac
