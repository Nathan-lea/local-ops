#!/bin/bash

# ==============================================================================
# local-ops 包管理脚本
# ==============================================================================
# 功能: 声明式包管理 — 读取 inventory/local.yaml 同步系统包状态
# 子命令: bootstrap, list, diff, sync, update
# ==============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"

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

选项:
  --prune      (sync) 同时删除未在 inventory 中声明的包
  --yes, -y    跳过交互确认
  -h, --help   显示帮助
EOF
    exit 0
}

# --- 获取当前系统包列表 ---
get_explicit_packages() {
    pacman -Qe --color never 2>/dev/null | awk '{print $1}' | sort
}

get_aur_packages() {
    pacman -Qm --color never 2>/dev/null | awk '{print $1}' | sort
}

get_official_explicit() {
    comm -23 <(get_explicit_packages) <(get_aur_packages)
}

get_aur_explicit() {
    comm -12 <(get_explicit_packages) <(get_aur_packages)
}

# --- 获取 inventory 声明的包列表 ---
get_declared_pacman() {
    yaml_list "packages.pacman" "$INVENTORY" 2>/dev/null | sort
}

get_declared_aur() {
    yaml_list "packages.aur" "$INVENTORY" 2>/dev/null | sort
}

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

    # 用 Python 更新 inventory 中的 packages 部分
    python3 -c "
import yaml, sys

with open('$INVENTORY', 'r') as f:
    d = yaml.safe_load(f)

official = '''$official'''.strip().split('\n')
aur = '''$aur'''.strip().split('\n')

d['packages'] = {
    'pacman': sorted([p for p in official if p]),
    'aur': sorted([p for p in aur if p])
}
d['updated_at'] = '$(date +%Y-%m-%d)'

with open('$INVENTORY', 'w') as f:
    yaml.dump(d, f, default_flow_style=False, allow_unicode=True, sort_keys=False)
"

    log_success "inventory 已更新: ${official_count} pacman + ${aur_count} AUR"
    log_warn "请审阅 inventory/local.yaml 中的包列表"
}

# --- 子命令: list ---
cmd_list() {
    local declared_pac declared_aur installed_pac installed_aur
    declared_pac=$(get_declared_pacman)
    declared_aur=$(get_declared_aur)
    installed_pac=$(get_official_explicit)
    installed_aur=$(get_aur_explicit)

    local pac_declared aur_declared pac_installed aur_installed
    pac_declared=$(echo "$declared_pac" | wc -l)
    aur_declared=$(echo "$declared_aur" | wc -l)
    pac_installed=$(echo "$installed_pac" | wc -l)
    aur_installed=$(echo "$installed_aur" | wc -l)

    local pac_missing aur_missing pac_extra aur_extra
    pac_missing=$(comm -23 <(echo "$declared_pac") <(echo "$installed_pac") | wc -l)
    aur_missing=$(comm -23 <(echo "$declared_aur") <(echo "$installed_aur") | wc -l)
    pac_extra=$(comm -13 <(echo "$declared_pac") <(echo "$installed_pac") | wc -l)
    aur_extra=$(comm -13 <(echo "$declared_aur") <(echo "$installed_aur") | wc -l)

    echo ""
    echo "包管理状态概览:"
    echo ""
    printf "  %-16s %8s %8s %8s %8s\n" "类型" "声明" "已装" "待装" "多余"
    printf "  %-16s %8s %8s %8s %8s\n" "----" "----" "----" "----" "----"
    printf "  %-16s %8s %8s %8s %8s\n" "官方仓库" "$pac_declared" "$pac_installed" "$pac_missing" "$pac_extra"
    printf "  %-16s %8s %8s %8s %8s\n" "AUR" "$aur_declared" "$aur_installed" "$aur_missing" "$aur_extra"
    echo ""
}

# --- 子命令: diff ---
cmd_diff() {
    local declared_pac declared_aur installed_pac installed_aur
    declared_pac=$(get_declared_pacman)
    declared_aur=$(get_declared_aur)
    installed_pac=$(get_official_explicit)
    installed_aur=$(get_aur_explicit)

    local to_install_pac to_install_aur to_remove_pac to_remove_aur
    to_install_pac=$(comm -23 <(echo "$declared_pac") <(echo "$installed_pac"))
    to_install_aur=$(comm -23 <(echo "$declared_aur") <(echo "$installed_aur"))
    to_remove_pac=$(comm -13 <(echo "$declared_pac") <(echo "$installed_pac"))
    to_remove_aur=$(comm -13 <(echo "$declared_aur") <(echo "$installed_aur"))

    echo ""
    if [[ -n "$to_install_pac" ]]; then
        echo -e "  ${GREEN}[安装]${NC} 官方仓库:"
        echo "$to_install_pac" | sed 's/^/    /'
    fi
    if [[ -n "$to_install_aur" ]]; then
        echo -e "  ${GREEN}[安装]${NC} AUR:"
        echo "$to_install_aur" | sed 's/^/    /'
    fi
    if [[ "$PRUNE" == true ]]; then
        if [[ -n "$to_remove_pac" ]]; then
            echo -e "  ${RED}[删除]${NC} 官方仓库:"
            echo "$to_remove_pac" | sed 's/^/    /'
        fi
        if [[ -n "$to_remove_aur" ]]; then
            echo -e "  ${RED}[删除]${NC} AUR:"
            echo "$to_remove_aur" | sed 's/^/    /'
        fi
    fi

    local install_count remove_count
    install_count=$(( $(echo "$to_install_pac" | grep -c . || echo 0) + $(echo "$to_install_aur" | grep -c . || echo 0) ))
    remove_count=$(( $(echo "$to_remove_pac" | grep -c . || echo 0) + $(echo "$to_remove_aur" | grep -c . || echo 0) ))

    echo ""
    echo "  需安装: ${install_count} 个包"
    if [[ "$PRUNE" == true ]]; then
        echo "  需删除: ${remove_count} 个包"
    else
        echo "  多余包: ${remove_count} 个 (使用 --prune 删除)"
    fi
    echo ""
}

# --- 子命令: sync ---
cmd_sync() {
    local declared_pac declared_aur installed_pac installed_aur
    declared_pac=$(get_declared_pacman)
    declared_aur=$(get_declared_aur)
    installed_pac=$(get_official_explicit)
    installed_aur=$(get_aur_explicit)

    # 安装缺失的官方仓库包
    local to_install_pac
    to_install_pac=$(comm -23 <(echo "$declared_pac") <(echo "$installed_pac"))
    if [[ -n "$to_install_pac" ]]; then
        local count
        count=$(echo "$to_install_pac" | grep -c .)
        log_info "安装 ${count} 个官方仓库包..."
        local confirm_flag=""
        [[ "$SKIP_CONFIRM" == true ]] && confirm_flag="--noconfirm"
        echo "$to_install_pac" | xargs sudo pacman -S --needed $confirm_flag
        log_success "官方仓库包安装完成"
    fi

    # 安装缺失的 AUR 包
    local to_install_aur
    to_install_aur=$(comm -23 <(echo "$declared_aur") <(echo "$installed_aur"))
    if [[ -n "$to_install_aur" ]]; then
        local count
        count=$(echo "$to_install_aur" | grep -c .)
        log_info "安装 ${count} 个 AUR 包..."
        local confirm_flag=""
        [[ "$SKIP_CONFIRM" == true ]] && confirm_flag="--noconfirm"
        echo "$to_install_aur" | xargs yay -S --needed $confirm_flag
        log_success "AUR 包安装完成"
    fi

    # 删除多余包（需 --prune）
    if [[ "$PRUNE" == true ]]; then
        local to_remove_pac to_remove_aur
        to_remove_pac=$(comm -13 <(echo "$declared_pac") <(echo "$installed_pac"))
        to_remove_aur=$(comm -13 <(echo "$declared_aur") <(echo "$installed_aur"))
        local to_remove
        to_remove=$(echo -e "${to_remove_pac}\n${to_remove_aur}" | sed '/^$/d' | sort)

        if [[ -n "$to_remove" ]]; then
            local count
            count=$(echo "$to_remove" | grep -c .)
            log_warn "发现 ${count} 个未声明的包:"
            echo "$to_remove" | sed 's/^/  /'
            echo ""

            if [[ "$SKIP_CONFIRM" != true ]]; then
                read -rp "确认删除这些包？[y/N] " answer
                [[ "$answer" != "y" && "$answer" != "Y" ]] && { log_info "跳过删除"; return; }
            fi

            echo "$to_remove" | xargs sudo pacman -Rns --noconfirm
            log_success "多余包已删除"
        fi
    fi

    if [[ -z "$to_install_pac" && -z "$to_install_aur" ]]; then
        log_success "所有声明的包已安装"
    fi
}

# --- 子命令: update ---
cmd_update() {
    log_info "更新官方仓库..."
    sudo pacman -Syu --noconfirm
    log_success "官方仓库更新完成"

    log_info "更新 AUR..."
    yay -Syu --noconfirm
    log_success "AUR 更新完成"

    local orphan_count
    orphan_count=$(pacman -Qdt 2>/dev/null | wc -l || echo 0)
    if [[ "$orphan_count" -gt 0 ]]; then
        log_warn "${orphan_count} 个孤立包可清理: pacman -Qdtq | sudo pacman -Rns -"
    fi

    log_success "全系统更新完成"
}

# --- 参数解析 ---
if [[ $# -lt 1 ]]; then
    usage
fi

COMMAND="$1"
shift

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
    *)         log_error "未知命令: $COMMAND"; usage ;;
esac
