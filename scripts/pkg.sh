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
INVENTORY="${PKG_INVENTORY:-${PROJECT_ROOT}/inventory/local.yaml}"

source "${PROJECT_ROOT}/scripts/lib/lib-yaml.sh"
source "${PROJECT_ROOT}/scripts/lib/lib-util.sh"
source "${PROJECT_ROOT}/scripts/lib/lib-common.sh"
init_logging "$@"
LOG_FILE="${PKG_LOG_FILE:-${LOG_FILE}}"

AUR_AUDIT_BIN="${PROJECT_ROOT}/scripts/security/aur-audit.sh"
PRUNE=false
SKIP_CONFIRM=false
PRECHECK_INTERACTIVE=false
ALLOW_AUR_RISK=false
AUR_GATE_FAILED=false
AUR_POSTVERIFY_FAILED=false
declare -a IGNORE_ARGS=()
declare -a AUR_APPROVED=()
declare -a AUR_SKIPPED=()
declare -A AUR_OLD_VERSIONS=()

usage() {
    cat <<EOF
用法: $0 <命令> [选项]

命令:
  bootstrap    从当前系统生成初始 inventory 包列表
  list         显示声明 vs 实际的差异概览
  diff         干运行模式，预览 sync 操作
  sync         安装缺失包（--prune 同时删除多余包）
  update       升级前预检 + 全系统更新（pacman + yay）
  precheck     升级前预检（只读报告；--prune 时进入确认删除流程）
  cache        显示/清理 pacman 和 yay 缓存
  orphans      显示/清理孤立包

选项:
  --prune      (sync/orphans/precheck) 同时删除多余包/预检候选
  --yes, -y    跳过交互确认（不授权预检删除候选，也不绕过 AUR 审计）
  --allow-aur-risk  跳过 AUR 安全闸门（记录 WARN，请谨慎使用）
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

# --- 预检: ignore 列表（inventory 为唯一真相源）---
get_declared_ignore() {
    yaml_list "packages.ignore" "$INVENTORY" 2>/dev/null | sed '/^$/d' || true
}

# --- 预检: 已声明 AUR 包 + 其本地依赖闭包（用于排除误报）---
get_aur_closure() {
    local declared p
    declared=$(get_declared_aur)
    [[ -z "$declared" ]] && return 0
    {
        echo "$declared"
        if command -v pactree >/dev/null 2>&1; then
            while IFS= read -r p; do
                [[ -z "$p" ]] && continue
                pactree -l "$p" 2>/dev/null || true
            done <<< "$declared"
        else
            echo "[WARN] pactree 不可用，AUR 闭包仅使用 inventory 声明列表" >&2
        fi
    } | sed -E 's/[<>=].*$//' | sed '/^$/d' | sort -u
}

# --- 预检: 已安装但不在任何启用仓库、且不属于 AUR 闭包的包 ---
# 输出: name<TAB>version
find_stale_packages() {
    local tmp_all tmp_known
    tmp_all=$(mktemp)
    tmp_known=$(mktemp)
    pacman -Q --color never 2>/dev/null > "$tmp_all" || true
    {
        pacman -Slq 2>/dev/null || true
        get_aur_closure
    } | sort -u > "$tmp_known"
    awk 'NR==FNR { known[$1]=1; next } !($1 in known) { print $1 "\t" $2 }' "$tmp_known" "$tmp_all" | sort
    rm -f "$tmp_all" "$tmp_known"
}

# --- 预检: ignore 项校验 ---
# 输出: KIND|包名|版本|说明  (KIND: DEPENDENCY / STALE_IGNORE / NOT_IN_REPO)
check_ignored_dependencies() {
    local ignore_list ignored installed rev deps r dep_count
    ignore_list=$(get_declared_ignore)
    [[ -z "$ignore_list" ]] && { log_info "ignore 列表为空，跳过校验"; return 0; }
    while IFS= read -r ignored; do
        [[ -z "$ignored" ]] && continue
        installed=$(pacman -Q "$ignored" 2>/dev/null | awk '{print $2}' || true)
        if [[ -z "$installed" ]]; then
            echo "STALE_IGNORE|$ignored|-|未安装，可考虑从 ignore 移除"
            continue
        fi
        rev=$(pactree -rl "$ignored" 2>/dev/null | sed -E 's/[<>=].*$//' | grep -vxF "$ignored" | sort -u || true)
        deps=""
        dep_count=0
        while IFS= read -r r; do
            [[ -z "$r" ]] && continue
            if grep -qxF "$r" <<< "$ignore_list"; then continue; fi
            dep_count=$((dep_count + 1))
            (( dep_count <= 5 )) && deps="${deps:+$deps, }$r"
        done <<< "$rev"
        (( dep_count > 5 )) && deps="${deps} ... 等 ${dep_count} 个包"
        if [[ -n "$deps" ]]; then
            echo "DEPENDENCY|$ignored|$installed|被以下包依赖: $deps"
        elif ! pacman -Si "$ignored" >/dev/null 2>&1; then
            echo "NOT_IN_REPO|$ignored|$installed|不在启用仓库（遗留包或 AUR）"
        fi
    done <<< "$ignore_list"
}

# --- 预检: 从 inventory 构造 --ignore 参数数组 ---
build_ignore_args() {
    IGNORE_ARGS=()
    local p
    while IFS= read -r p; do
        [[ -z "$p" ]] && continue
        IGNORE_ARGS+=(--ignore "$p")
    done < <(get_declared_ignore)
}

# --- AUR 审计闸门辅助函数 -----------------------------------------------------

# 数组 -> 换行分隔字符串（空数组输出空串，避免 printf 产生空行）
aur_array_to_lines() {
    (( $# > 0 )) || return 0
    printf '%s\n' "$@"
}

# 返回 "aur-audit: skipped=[a,b]" 片段；无跳过项时返回空串
aur_audit_summary_part() {
    (( ${#AUR_SKIPPED[@]} > 0 )) || return 0
    local joined
    joined=$(IFS=,; printf '%s' "${AUR_SKIPPED[*]}")
    printf 'aur-audit: skipped=[%s]' "${joined}"
    return 0
}

aur_audit_append_summary() {
    local part
    part=$(aur_audit_summary_part)
    if [[ -n "${part}" ]]; then
        LOG_SUMMARY="${LOG_SUMMARY:+${LOG_SUMMARY}; }${part}"
    fi
    if [[ "${AUR_GATE_FAILED}" == true ]]; then
        LOG_SUMMARY="${LOG_SUMMARY:+${LOG_SUMMARY}; }aur-audit: gate failed"
    fi
    return 0
}

# 调用 aur-audit.sh gate，按 TSV 第 4 列（跳过原因）过滤。
# 只有原因列为空才算批准；BLOCK + 空原因表示已在 tty 确认，同样批准。
# 全局输出: AUR_APPROVED / AUR_SKIPPED / AUR_GATE_FAILED。
gate_aur_packages() {
    local -a packages=("$@")
    AUR_APPROVED=()
    AUR_SKIPPED=()
    AUR_GATE_FAILED=false
    (( ${#packages[@]} > 0 )) || return 0

    if [[ "${ALLOW_AUR_RISK}" == true ]]; then
        log_warn "--allow-aur-risk: 跳过 AUR 安全闸门（${#packages[@]} 个包未经审计）"
        AUR_APPROVED=("${packages[@]}")
        return 0
    fi
    if [[ ! -f "${AUR_AUDIT_BIN}" ]]; then
        AUR_APPROVED=("${packages[@]}")
        return 0
    fi

    local -A requested=()
    local p
    for p in "${packages[@]}"; do
        requested["${p}"]=1
    done

    local gate_file rc=0
    gate_file=$(mktemp "${TMPDIR:-/tmp}/local-ops-aur-gate.XXXXXX")
    bash "${AUR_AUDIT_BIN}" gate --out "${gate_file}" "${packages[@]}" || rc=$?

    case "${rc}" in
        0)
            local row pkg verdict score reason p valid
            local -a cols=()
            local -A seen=()
            while IFS= read -r row; do
                [[ -z "${row}" ]] && continue
                IFS=$'\t' read -r -a cols <<< "${row}"
                pkg="${cols[0]:-}"
                verdict="${cols[1]:-}"
                score="${cols[2]:-}"
                reason="${cols[3]:-}"
                [[ -n "${requested[${pkg}]:-}" ]] || continue
                seen["${pkg}"]=1
                # 空原因不再是唯一放行条件：字段缺失/结论非法一律跳过（fail-closed）。
                # 闸门故障写出空结论行时，旧逻辑会据此批准并安装未经审计的包。
                valid=false
                case "${verdict}" in
                    ALLOW|REVIEW|BLOCK) valid=true ;;
                esac
                if [[ -z "${pkg}" || -z "${score}" || "${valid}" != true ]]; then
                    log_error "aur-audit: 闸门 TSV 行无效（pkg=${pkg}, verdict=${verdict}, score=${score}），按跳过处理"
                    AUR_SKIPPED+=("${pkg}")
                    continue
                fi
                if [[ -z "${reason}" ]]; then
                    AUR_APPROVED+=("${pkg}")
                else
                    AUR_SKIPPED+=("${pkg}")
                fi
            done < "${gate_file}"
            # TSV 缺行也按跳过处理，绝不静默安装未经审计的包。
            for p in "${packages[@]}"; do
                [[ -n "${seen[${p}]:-}" ]] || AUR_SKIPPED+=("${p}")
            done
            ;;
        4)
            log_warn "aur-audit 配置已禁用（enabled: false），AUR 闸门绕过"
            AUR_APPROVED=("${packages[@]}")
            ;;
        *)
            # 2=用法/非法包名, 3=审计器故障, 其它=未知：一律 fail-closed。
            log_error "aur-audit 闸门失败（exit=${rc}）：跳过全部 AUR 包（fail-closed）"
            AUR_GATE_FAILED=true
            AUR_SKIPPED=("${packages[@]}")
            ;;
    esac
    rm -f "${gate_file}"
    return 0
}

# 升级后复核被跳过的 AUR 包：版本被改动即 fail-closed（update 非零退出）。
aur_audit_postverify() {
    AUR_POSTVERIFY_FAILED=false
    [[ -f "${AUR_AUDIT_BIN}" ]] || return 0
    [[ "${ALLOW_AUR_RISK}" == true ]] && return 0
    local pkg old current rc
    for pkg in "$@"; do
        old="${AUR_OLD_VERSIONS[${pkg}]:-}"
        # 旧版本没抓到就不是"无事可做"：无法证明版本未变，必须 fail-closed。
        if [[ -z "${old}" ]]; then
            log_error "aur-audit: post-verify 缺少旧版本记录: ${pkg}（无法复核，按失败处理）"
            AUR_POSTVERIFY_FAILED=true
            continue
        fi
        current=""
        rc=0
        current=$(bash "${AUR_AUDIT_BIN}" verify "${pkg}" "${old}" 2>/dev/null) || rc=$?
        case "${rc}" in
            0)
                if [[ "${current}" != "${old}" ]]; then
                    log_error "aur-audit: post-verify 版本不一致: ${pkg} ${old} -> ${current}"
                    AUR_POSTVERIFY_FAILED=true
                fi
                ;;
            1)
                log_error "aur-audit: post-verify 版本已变化: ${pkg} ${old} -> ${current}"
                AUR_POSTVERIFY_FAILED=true
                ;;
            *)
                log_error "aur-audit: post-verify 无法复核: ${pkg} (exit=${rc})"
                AUR_POSTVERIFY_FAILED=true
                ;;
        esac
    done
    return 0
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

    # AUR 安全闸门：先审计，再决定装哪些（--yes 不绕过，--allow-aur-risk 才绕过）。
    local -a aur_candidates=()
    if [[ -n "${to_install_aur}" ]]; then
        mapfile -t aur_candidates <<< "${to_install_aur}"
    fi
    gate_aur_packages "${aur_candidates[@]}"
    to_install_aur=$(aur_array_to_lines "${AUR_APPROVED[@]}")

    if [[ -n "${to_install_aur}" ]]; then
        local count; count=$(echo "${to_install_aur}" | grep -c .)
        log_info "安装 ${count} 个 AUR 包..."
        local cf=""; [[ "${SKIP_CONFIRM}" == true ]] && cf="--noconfirm"
        echo "${to_install_aur}" | xargs yay -S --needed ${cf}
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
                [[ "$answer" != "y" && "$answer" != "Y" ]] && {
                    LOG_SUMMARY="sync: installed, 跳过删除"
                    aur_audit_append_summary
                    log_info "跳过删除"; return
                }
            fi
            echo "${to_remove}" | xargs sudo pacman -Rns --noconfirm
            log_success "多余包已删除"
        fi
    fi

    local ipac iaur
    ipac=$(echo "${to_install_pac}" | grep -c . || true)
    iaur=$(echo "${to_install_aur}" | grep -c . || true)
    LOG_SUMMARY="sync: installed ${ipac} pac + ${iaur} aur"
    aur_audit_append_summary
    if [[ "${ipac}" -eq 0 && "${iaur}" -eq 0 ]]; then
        log_success "所有声明的包已安装"
    fi
}

# --- 预检: 交互选择并删除候选包（只在用户明确确认后执行）---
select_and_remove_stale() {
    local candidates_file="$1"
    [[ -s "$candidates_file" ]] || return 0

    local -a names=()
    local p ver
    while IFS=$'\t' read -r p ver; do
        names+=("$p")
    done < "$candidates_file"
    local n=${#names[@]}

    echo ""
    log_info "发现 ${n} 个删除候选（回车=全不选，a=全部，或输入编号如 1,3,5）"
    local choice
    read -rp "选择要删除的包: " choice
    [[ -z "$choice" ]] && { log_info "已跳过删除"; return 0; }

    local -a selected=()
    if [[ "$choice" == "a" || "$choice" == "A" ]]; then
        selected=("${names[@]}")
    else
        local -a ids=()
        IFS=',' read -ra ids <<< "$choice"
        local id
        for id in "${ids[@]}"; do
            id=$(echo "$id" | tr -d '[:space:]')
            if [[ ! "$id" =~ ^[0-9]+$ ]]; then log_warn "无效编号: $id"; continue; fi
            if (( id >= 1 && id <= n )); then
                selected+=("${names[$((id-1))]}")
            else
                log_warn "编号越界: $id"
            fi
        done
    fi
    if (( ${#selected[@]} == 0 )); then
        log_info "未选中任何包"
        return 0
    fi

    echo ""
    log_info "pacman -Rp 干跑（仅展示将删除的目标）:"
    pacman -Rp "${selected[@]}" 2>&1 | sed 's/^/  /' || true
    local versions
    versions=$(pacman -Q "${selected[@]}" 2>/dev/null || true)
    echo ""
    local yn
    read -rp "确认删除以上包？[y/N] " yn
    if [[ "$yn" != "y" && "$yn" != "Y" ]]; then
        log_info "取消删除"
        return 0
    fi

    sudo pacman -Rns "${selected[@]}" --noconfirm
    log_success "已删除 ${#selected[@]} 个包"

    local logfile
    logfile="$PROJECT_ROOT/ops-log/$(date +%Y-%m-%d)_pkg-precheck-remove.md"
    {
        echo "# 升级前预检删除记录 - $(date +%Y-%m-%d)"
        echo ""
        echo "## 删除的包（删除前版本）"
        echo '```'
        echo "$versions"
        echo '```'
        echo ""
        echo "## 回滚方案"
        echo '```bash'
        echo "# 仍在仓库的包:"
        echo "sudo pacman -S ${selected[*]}"
        echo "# 已从仓库移除的包（需有归档包文件）:"
        echo "sudo pacman -U /path/to/<包名>-<版本>-x86_64.pkg.tar.zst"
        echo '```'
    } >> "$logfile"
    log_info "已写入 $logfile"
}

# --- 子命令: precheck（只读报告；--prune 或 update 调用时进入确认删除）---
cmd_precheck() {
    local stale_file candidates_file ignore_file
    stale_file=$(mktemp)
    candidates_file=$(mktemp)
    ignore_file=$(mktemp)

    find_stale_packages > "$stale_file"
    local stale_count
    stale_count=$(grep -c . "$stale_file" || true)

    local patterns
    patterns=$(yaml_list "precheck.cleanup_patterns" "$INVENTORY" 2>/dev/null || true)
    [[ -z "$patterns" ]] && patterns='^lib32-'

    local p ver pat matched
    while IFS=$'\t' read -r p ver; do
        [[ -z "$p" ]] && continue
        matched=false
        while IFS= read -r pat; do
            [[ -z "$pat" ]] && continue
            if [[ "$p" =~ $pat ]]; then matched=true; break; fi
        done <<< "$patterns"
        [[ "$matched" == true ]] && printf '%s\t%s\n' "$p" "$ver" >> "$candidates_file"
    done < "$stale_file"
    local cand_count
    cand_count=$(grep -c . "$candidates_file" || true)

    echo ""
    log_info "=== 升级前预检 ==="
    echo ""
    echo "[高危] 非仓库包 · 删除候选（匹配 cleanup_patterns）:"
    if (( cand_count > 0 )); then
        local i=1
        while IFS=$'\t' read -r p ver; do
            printf "  [%2d] %-34s %s\n" "$i" "$p" "$ver"
            i=$((i + 1))
        done < "$candidates_file"
    else
        echo "  （无）"
    fi

    echo ""
    echo "[参考] 其它非仓库包（多为 AUR，仅统计不删）:"
    comm -23 <(cut -f1 "$stale_file" | sort) <(cut -f1 "$candidates_file" | sort) | sed 's/^/  /' || true

    echo ""
    echo "[ignore 校验]:"
    check_ignored_dependencies > "$ignore_file"
    local kind name iversion detail warn=0
    while IFS='|' read -r kind name iversion detail; do
        [[ -z "$kind" ]] && continue
        case "$kind" in
            DEPENDENCY)   echo -e "  ${YELLOW}[依赖冲突]${NC} $name $iversion — $detail"; warn=$((warn + 1)) ;;
            STALE_IGNORE) echo -e "  [已失效]   $name — $detail" ;;
            NOT_IN_REPO)  echo -e "  [非仓库]   $name $iversion — $detail" ;;
        esac
    done < "$ignore_file"
    (( warn == 0 )) && echo "  无被依赖的 ignore 项"

    echo ""
    log_info "预检完成: ${stale_count} 个非仓库包, ${cand_count} 个删除候选, ${warn} 个 ignore 依赖冲突"
    LOG_SUMMARY="precheck: ${stale_count} stale, ${cand_count} candidates, ${warn} ignore warnings"

    if [[ "$PRECHECK_INTERACTIVE" == "true" || "$PRUNE" == true ]]; then
        if [[ "$SKIP_CONFIRM" == "true" ]]; then
            log_warn "--yes: 跳过删除确认（不授权删除）"
        else
            select_and_remove_stale "$candidates_file"
        fi
    fi

    rm -f "$stale_file" "$candidates_file" "$ignore_file"
}

# --- 子命令: update ---
cmd_update() {
    local UPDATE_FAILED=false

    if [[ "$(yaml_get 'precheck.enabled' "$INVENTORY" 2>/dev/null || true)" == "True" ]]; then
        PRECHECK_INTERACTIVE=true
        cmd_precheck
        [[ "$SKIP_CONFIRM" == "true" ]] && log_warn "预检发现未处理（--yes 不授权删除）"
    fi

    build_ignore_args

    log_info "更新官方仓库..."
    sudo pacman -Syu --noconfirm "${IGNORE_ARGS[@]}" || UPDATE_FAILED=true
    log_success "官方仓库更新完成"

    # 包数据库已刷新：待升级 AUR 包 = yay -Quq ∩ pacman -Qm。
    local -a aur_pending=()
    local quq="" aur_installed="" p v=""
    AUR_OLD_VERSIONS=()
    if command -v yay >/dev/null 2>&1; then
        quq=$(yay -Quq 2>/dev/null | LC_ALL=C sort -u || true)
        aur_installed=$(pacman -Qm --color never 2>/dev/null | awk '{print $1}' | LC_ALL=C sort -u || true)
        if [[ -n "${quq}" && -n "${aur_installed}" ]]; then
            local pending_list=""
            pending_list=$(comm -12 <(printf '%s\n' "${quq}") <(printf '%s\n' "${aur_installed}") || true)
            while IFS= read -r p; do
                [[ -n "${p}" ]] && aur_pending+=("${p}")
            done <<< "${pending_list}"
        fi
    fi
    for p in "${aur_pending[@]}"; do
        v=$(pacman -Q "${p}" 2>/dev/null | awk '{print $2}' || true)
        [[ -n "${v}" ]] && AUR_OLD_VERSIONS["${p}"]="${v}"
    done

    gate_aur_packages "${aur_pending[@]}"
    local -a aur_rejected=("${AUR_SKIPPED[@]}")
    for p in "${aur_rejected[@]}"; do
        IGNORE_ARGS+=(--ignore "${p}")
    done
    if (( ${#aur_rejected[@]} > 0 )); then
        log_warn "aur-audit: 跳过 ${#aur_rejected[@]} 个 AUR 升级（--ignore 仅传给 yay）"
    fi

    log_info "更新 AUR..."
    yay -Syu --noconfirm "${IGNORE_ARGS[@]}" || UPDATE_FAILED=true
    log_success "AUR 更新完成"

    local orphan
    orphan=$(pacman -Qdt 2>/dev/null | wc -l) || orphan=0
    if [[ "${UPDATE_FAILED}" == "true" ]]; then
        LOG_SUMMARY="update: 部分失败 (查看上方错误)"
        log_warn "更新过程中有包安装失败，请检查输出"
    else
        LOG_SUMMARY="update: 完成, ${orphan} orphans"
    fi
    [[ "${orphan}" -gt 0 ]] && log_warn "${orphan} 个孤立包: pkg.sh orphans"

    aur_audit_postverify "${aur_rejected[@]}"
    aur_audit_append_summary
    if [[ "${AUR_POSTVERIFY_FAILED}" == true ]]; then
        log_error "aur-audit: post-verify failed"
        LOG_SUMMARY="${LOG_SUMMARY}; aur-audit: post-verify failed"
        exit 1
    fi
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
[[ "$1" == "-h" || "$1" == "--help" ]] && usage
COMMAND="$1"; shift

while [[ $# -gt 0 ]]; do
    case "$1" in
        --prune)   PRUNE=true; shift ;;
        --yes|-y)  SKIP_CONFIRM=true; shift ;;
        --allow-aur-risk) ALLOW_AUR_RISK=true; shift ;;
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
    precheck)  cmd_precheck ;;
    cache)     cmd_cache ;;
    orphans)   cmd_orphans ;;
    *)         log_error "未知命令: $COMMAND"; usage ;;
esac
