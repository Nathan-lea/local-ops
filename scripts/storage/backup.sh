#!/bin/bash
# ==============================================================================
# local-ops 备份框架脚本
# ==============================================================================
# 功能: 支持 rsync / restic 的声明式备份框架
# 子命令: status, run, list
# ==============================================================================
# TODO: 使用前需配置 inventory/local.yaml 中的 backup 节
# TODO# 备份目标未配置，需先执行 design → confirm 流程
# ==============================================================================

set -euo pipefail

SCRIPT_DIR=""
PROJECT_ROOT=""
if [[ ! -d "/scripts" && -d "/local-ops/scripts" ]]; then
  PROJECT_ROOT="/local-ops"
fi
INVENTORY="/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"

usage() {
    cat <<EOF
用法: $0 <命令>

命令:
  status      显示备份配置和状态
  run         执行一次备份（需先配置 inventory）
  list        列出可用备份

  -h, --help  显示帮助
EOF
    exit 0
}

get_backup_config() {
    local key="${1:-}"
    yaml_get "backup.${key}" "$INVENTORY" 2>/dev/null || echo ""
}

cmd_status() {
    echo ""
    log_info "备份配置状态"

    local target type paths schedule retention
    target=$(get_backup_config "target")
    type=$(get_backup_config "type")
    paths=$(yaml_list "backup.paths" "$INVENTORY" 2>/dev/null || true)
    schedule=$(get_backup_config "schedule")
    retention=$(get_backup_config "retention")

    echo "  备份类型: ${type:-未配置}"
    echo "  备份目标: ${target:-未配置}"
    echo "  备份路径:"
    [[ -z "$paths" ]] && echo "    未配置" || echo "$paths" | sed 's/^/    /'
    echo "  备份计划: ${schedule:-未配置}"
    echo "  保留策略: ${retention:-未配置}"

    echo ""
    if [[ -z "$target" || -z "$type" ]]; then
        log_warn "备份未配置。请先在 inventory/local.yaml 中配置 backup 节"
        log_info "配置后运行: sudo ./scripts/storage/backup.sh run"
    else
        log_info "备份已配置: ${type} → ${target}"
    fi
}

cmd_run() {
    local target type
    target=$(get_backup_config "target")
    type=$(get_backup_config "type")

    if [[ -z "$target" || -z "$type" ]]; then
        log_error "备份未配置。请先设计并配置 inventory/local.yaml 中的 backup 节"
        log_info "流程: docs/ → 确认 → 配置 inventory → 执行 backup.sh run"
        LOG_SUMMARY="backup-run: 未配置"
        exit 1
    fi

    log_info "备份类型: ${type}"
    log_info "备份目标: ${target}"
    log_warn "备份功能需要先走设计流程 (docs/)，确认后执行"
    echo ""
    log_info "占位 — 备份逻辑待实现"
}

cmd_list() {
    local target
    target=$(get_backup_config "target")
    if [[ -z "$target" ]]; then
        log_warn "备份未配置，无可用列表"
        return
    fi
    log_info "备份列表（${target}）"
    log_info "占位 — 列表逻辑待实现"
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
COMMAND="$1"; shift
LOG_SUMMARY="backup-${COMMAND}"
case "$COMMAND" in
    status) cmd_status ;;
    run)    cmd_run ;;
    list)   cmd_list ;;
    -h|--help) usage ;;
    *)      LOG_SUMMARY="backup-error"; log_error "未知命令: ${COMMAND}"; usage ;;
esac
