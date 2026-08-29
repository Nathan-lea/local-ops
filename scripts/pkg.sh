#!/bin/bash

# ==============================================================================
# local-ops 包管理脚本
# ==============================================================================
# 功能: 声明式包管理 — 读取 inventory/local.yaml 同步系统包状态
# 子命令: bootstrap, list, diff, sync, update, cache, orphans
# ==============================================================================

set -euo pipefail

#RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
#
#log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
#log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
#log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
#log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"

PRUNE=false
SKIP_CONFIRM=false

usage() {
    cat <<EOF
用法: $0 <命令> [选项]

命令:
  bootstrap    从当前系统生成初始 inventory 包列表
  list         显示声明 vs 实际的差异概览
  diff         干运行模式，预览 sync 操作
  sync         安装缺失包（--prune 同时删除多余包）
  update       全系统更新（pacman + yay）
  cache        显示/清理 pacman 和 yay 缓存
  orphans      显示/清理孤立包

选项:
  --prune      (sync/orphans) 同时删除多余包
  --yes, -y    跳过交互确认
  -h, --help   显示帮助
EOF
    exit 0
}

# --- 获取当前系统包列表 ---
get_explicit_packages() { pacman -Qe --color never 2>/dev/null | awk '{print $1}' | sort; }
get_aur_packages()      { pacman -Qm --color never 2>/dev/null | awk '{print $1}' | sort; }
get_official_explicit() { comm -23 <(get_explicit_packages) <(get_aur_packages); }
get_aur_explicit()      { comm -12 <(get_explicit_packages) <(get_aur_packages); }
get_declared_pacman()   { yaml_list "packages.pacman" "$INVENTORY" 2>/dev/null | sort; }
get_declared_aur()      { yaml_list "packages.aur" "$INVENTORY" 2>/dev/null | sort; }

# --- 子命令: bootstrap ---
cmd_bootstrap() {
    log_info "扫描当前系统包列表..."
    local official aur
    official=$(get_official_explicit)
    aur=$(get_aur_explicit)
    local official_count aur_count
    official_count=$(echo "$official" | wc -l)
    aur_count=$(echo "$aur" | wc -l)
    log_info "发现 ${official_count} 个官方仓库包, ${aur_count} 个 AUR 包"

    python3 -c "
import yaml
with open('$INVENTORY', 'r') as f: d = yaml.safe_load(f)
official = '''$official'''.strip().split('\n')
aur = '''$aur'''.strip().split('\n')
d['packages'] = {'pacman': sorted([p for p in official if p]), 'aur': sorted([p for p in aur if p])}
d['updated_at'] = '$(date +%Y-%m-%d)'
with open('$INVENTORY', 'w') as f: yaml.dump(d, f, default_flow_style=False, allow_unicode=True, sort_keys=False)
"
    LOG_SUMMARY="bootstrap: ${official_count} pac + ${aur_count} aur"
    log_success "inventory 已更新: ${official_count} pacman + ${aur_count} AUR"
    log_warn "请审阅 inventory/local.yaml 中的包列表"
}

# --- 子命令: list ---
cmd_list() {
    local declared_pac declared_aur installed_pac installed_aur
    declared_pac=$(get_declared_pacman); declared_aur=$(get_declared_aur)
    installed_pac=$(get_official_explicit); installed_aur=$(get_aur_explicit)

    local pac_decl aur_decl pac_ins aur_ins
    pac_decl=$(echo "$declared_pac" | wc -l); aur_decl=$(echo "$declared_aur" | wc -l)
    pac_ins=$(echo "$installed_pac" | wc -l); aur_ins=$(echo "$installed_aur" | wc -l)

    local pac_miss aur_miss pac_xtra aur_xtra
    pac_miss=$(comm -23 <(echo "$declared_pac") <(echo "$installed_pac") | wc -l)
    aur_miss=$(comm -23 <(echo "$declared_aur") <(echo "$installed_aur") | wc -l)
    pac_xtra=$(comm -13 <(echo "$declared_pac") <(echo "$installed_pac") | wc -l)
    aur_xtra=$(comm -13 <(echo "$declared_aur") <(echo "$installed_aur") | wc -l)

    local orphan
    orphan=$(pacman -Qdt 2>/dev/null | wc -l) || orphan=0

    echo ""
    echo "包管理状态概览:"
    echo ""
    printf "  %-16s %8s %8s %8s %8s\n" "类型" "声明" "已装" "待装" "多余"
    printf "  %-16s %8s %8s %8s %8s\n" "----" "----" "----" "----" "----"
    printf "  %-16s %8s %8s %8s %8s\n" "官方仓库" "$pac_decl" "$pac_ins" "$pac_miss" "$pac_xtra"
    printf "  %-16s %8s %8s %8s %8s\n" "AUR" "$aur_decl" "$aur_ins" "$aur_miss" "$aur_xtra"
    echo ""
    echo "  孤立包: ${orphan} 个"
    echo ""
    LOG_SUMMARY="list: ${pac_decl}decl/${pac_ins}ins pac, ${aur_decl}decl/${aur_ins}ins aur, ${orphan} orphans"
}

# --- 子命令: diff ---
cmd_diff() {
    local declared_pac declared_aur installed_pac installed_aur
    declared_pac=$(get_declared_pacman); declared_aur=$(get_declared_aur)
    installed_pac=$(get_official_explicit); installed_aur=$(get_aur_explicit)

    local to_install_pac to_install_aur to_remove_pac to_remove_aur
    to_install_pac=$(comm -23 <(echo "$declared_pac") <(echo "$installed_pac"))
    to_install_aur=$(comm -23 <(echo "$declared_aur") <(echo "$installed_aur"))
    to_remove_pac=$(comm -13 <(echo "$declared_pac") <(echo "$installed_pac"))
    to_remove_aur=$(comm -13 <(echo "$declared_aur") <(echo "$installed_aur"))

    echo ""
    [[ -n "$to_install_pac" ]] && { echo -e "  ${GREEN}[安装]${NC} 官方仓库:"; echo "$to_install_pac" | sed 's/^/    /'; }
    [[ -n "$to_install_aur" ]] && { echo -e "  ${GREEN}[安装]${NC} AUR:"; echo "$to_install_aur" | sed 's/^/    /'; }
    if [[ "$PRUNE" == true ]]; then
        [[ -n "$to_remove_pac" ]] && { echo -e "  ${RED}[删除]${NC} 官方仓库:"; echo "$to_remove_pac" | sed 's/^/    /'; }
        [[ -n "$to_remove_aur" ]] && { echo -e "  ${RED}[删除]${NC} AUR:"; echo "$to_remove_aur" | sed 's/^/    /'; }
    fi

    local ic=0 rc=0
    [[ -z "$to_install_pac" ]] || ic=$(( ic + $(echo "$to_install_pac" | wc -l | tr -d '[:space:]') ))
    [[ -z "$to_install_aur" ]] || ic=$(( ic + $(echo "$to_install_aur" | wc -l | tr -d '[:space:]') ))
    [[ -z "$to_remove_pac" ]] || rc=$(( rc + $(echo "$to_remove_pac" | wc -l | tr -d '[:space:]') ))
    [[ -z "$to_remove_aur" ]] || rc=$(( rc + $(echo "$to_remove_aur" | wc -l | tr -d '[:space:]') ))
    echo ""; echo "  需安装: ${ic} 个包"
    LOG_SUMMARY="diff: +${ic} -${rc}"
    [[ "$PRUNE" == true ]] && echo "  需删除: ${rc} 个包" || echo "  多余包: ${rc} 个 (使用 --prune 删除)"
    echo ""
}

# --- 子命令: sync ---
cmd_sync() {
    local declared_pac declared_aur installed_pac installed_aur
    declared_pac=$(get_declared_pacman); declared_aur=$(get_declared_aur)
    installed_pac=$(get_official_explicit); installed_aur=$(get_aur_explicit)

    local to_install_pac to_install_aur
    to_install_pac=$(comm -23 <(echo "$declared_pac") <(echo "$installed_pac"))
    to_install_aur=$(comm -23 <(echo "$declared_aur") <(echo "$installed_aur"))

    if [[ -n "$to_install_pac" ]]; then
        local count; count=$(echo "$to_install_pac" | grep -c .)
        log_info "安装 ${count} 个官方仓库包..."
        local cf=""; [[ "$SKIP_CONFIRM" == true ]] && cf="--noconfirm"
        echo "$to_install_pac" | xargs sudo pacman -S --needed $cf
        log_success "官方仓库包安装完成"
    fi

    if [[ -n "$to_install_aur" ]]; then
        local count; count=$(echo "$to_install_aur" | grep -c .)
        log_info "安装 ${count} 个 AUR 包..."
        local cf=""; [[ "$SKIP_CONFIRM" == true ]] && cf="--noconfirm"
        echo "$to_install_aur" | xargs yay -S --needed $cf
        log_success "AUR 包安装完成"
    fi

    if [[ "$PRUNE" == true ]]; then
        local to_remove_pac to_remove_aur
        to_remove_pac=$(comm -13 <(echo "$declared_pac") <(echo "$installed_pac"))
        to_remove_aur=$(comm -13 <(echo "$declared_aur") <(echo "$installed_aur"))
        local to_remove
        to_remove=$(echo -e "${to_remove_pac}\n${to_remove_aur}" | sed '/^$/d' | sort)

        if [[ -n "$to_remove" ]]; then
            local count; count=$(echo "$to_remove" | grep -c .)
            log_warn "发现 ${count} 个未声明的包:"
            echo "$to_remove" | sed 's/^/  /'; echo ""
            if [[ "$SKIP_CONFIRM" != true ]]; then
                read -rp "确认删除这些包？[y/N] " answer
                [[ "$answer" != "y" && "$answer" != "Y" ]] && { LOG_SUMMARY="sync: installed, 跳过删除"; log_info "跳过删除"; return; }
            fi
            echo "$to_remove" | xargs sudo pacman -Rns --noconfirm
            log_success "多余包已删除"
        fi
    fi

    local ipac iaur
    ipac=$(echo "$to_install_pac" | grep -c . || echo 0)
    iaur=$(echo "$to_install_aur" | grep -c . || echo 0)
    LOG_SUMMARY="sync: installed ${ipac} pac + ${iaur} aur"
    [[ "$ipac" -eq 0 && "$iaur" -eq 0 ]] && log_success "所有声明的包已安装"
}

# --- 子命令: update ---
cmd_update() {
    local UPDATE_FAILED=false

    log_info "更新官方仓库..."
    sudo pacman -Syu --noconfirm || UPDATE_FAILED=true
    log_success "官方仓库更新完成"

    log_info "更新 AUR..."
    yay -Syu --noconfirm || UPDATE_FAILED=true
    log_success "AUR 更新完成"

    local orphan
    orphan=$(pacman -Qdt 2>/dev/null | wc -l) || orphan=0
    if [[ "$UPDATE_FAILED" == "true" ]]; then
        LOG_SUMMARY="update: 部分失败 (查看上方错误)"
        log_warn "更新过程中有包安装失败，请检查输出"
    else
        LOG_SUMMARY="update: 完成, ${orphan} orphans"
    fi
    [[ "$orphan" -gt 0 ]] && log_warn "${orphan} 个孤立包: pkg.sh orphans"
    log_success "全系统更新完成"
}

# --- 子命令: cache ---
cmd_cache() {
    echo ""
    log_info "Pacman 缓存"
    local pkg_cache_size
    pkg_cache_size=$(sudo du -sh /var/cache/pacman/pkg/ 2>/dev/null | awk '{print $1}' || echo "需 sudo 查看")
    echo "  缓存目录: /var/cache/pacman/pkg/"
    echo "  当前大小: ${pkg_cache_size}"

    local yay_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/yay"
    if [[ -d "$yay_cache_dir" ]]; then
        local yay_cache_size
        yay_cache_size=$(du -sh "$yay_cache_dir" 2>/dev/null | awk '{print $1}' || true)
        echo ""
        log_info "Yay 缓存"
        echo "  缓存目录: $yay_cache_dir"
        echo "  当前大小: ${yay_cache_size:-未知}"
    fi

    echo ""
    if [[ "$PRUNE" != true ]]; then
        LOG_SUMMARY="cache: 仅查看"
        log_info "使用 --prune 清理所有缓存"
        return
    fi

    if [[ "$SKIP_CONFIRM" != true ]]; then
        read -rp "确认清理包缓存？[y/N] " yn
        [[ "$yn" != "y" && "$yn" != "Y" ]] && { LOG_SUMMARY="cache: 跳过清理"; log_info "跳过清理"; return; }
    fi

    log_info "清理 pacman 缓存 (保留最近 3 个版本)..."
    sudo paccache -rk3 2>/dev/null && log_success "Pacman 缓存已清理" || log_warn "paccache 未安装"

    if command -v yay &>/dev/null && [[ -d "$yay_cache_dir" ]]; then
        log_info "清理 yay 缓存..."
        yay -Sc --noconfirm 2>/dev/null && log_success "Yay 缓存已清理" || true
    fi

    local new_size
    new_size=$(sudo du -sh /var/cache/pacman/pkg/ 2>/dev/null | awk '{print $1}' || echo "?")
    LOG_SUMMARY="cache: ${new_size} after prune"
    log_info "Pacman 缓存现在: ${new_size}"
}

# --- 子命令: orphans ---
cmd_orphans() {
    local orphans
    orphans=$(pacman -Qdt 2>/dev/null | awk '{print $1}' | sort || true)
    local count
    count=$(echo "$orphans" | grep -c . || echo 0)

    echo ""
    if [[ "$count" -eq 0 ]]; then
        LOG_SUMMARY="orphans: 0"
        log_success "无孤立包"
        return
    fi

    log_warn "发现 ${count} 个孤立包:"
    echo "$orphans" | sed 's/^/  /'
    echo ""
    log_info "孤立包通常是依赖残留，安全删除"

    if [[ "$PRUNE" != true ]]; then
        LOG_SUMMARY="orphans: ${count} (使用 --prune 删除)"
        log_info "使用 --prune 删除所有孤立包"
        return
    fi

    if [[ "$SKIP_CONFIRM" != true ]]; then
        read -rp "确认删除这些孤立包？[y/N] " yn
        [[ "$yn" != "y" && "$yn" != "Y" ]] && { log_info "跳过删除"; return; }
    fi

    echo "$orphans" | xargs sudo pacman -Rns --noconfirm
    local remaining
    remaining=$(pacman -Qdt 2>/dev/null | wc -l) || remaining=0
    LOG_SUMMARY="orphans: removed ${count}, ${remaining} remaining"
    [[ "$remaining" -gt 0 ]] && log_warn "剩余 ${remaining} 个孤立包（可能被多个包依赖）" || log_success "所有孤立包已删除"
}

# --- 参数解析 ---
[[ $# -lt 1 ]] && usage
COMMAND="$1"; shift

while [[ $# -gt 0 ]]; do
    case "$1" in
        --prune)   PRUNE=true; shift ;;
        --yes|-y)  SKIP_CONFIRM=true; shift ;;
        -h|--help) usage ;;
        *)         log_error "未知参数: $1"; exit 1 ;;
    esac
done

case "$COMMAND" in
    bootstrap) cmd_bootstrap ;;
    list)      cmd_list ;;
    diff)      cmd_diff ;;
    sync)      cmd_sync ;;
    update)    cmd_update ;;
    cache)     cmd_cache ;;
    orphans)   cmd_orphans ;;
    *)         log_error "未知命令: $COMMAND"; usage ;;
esac
