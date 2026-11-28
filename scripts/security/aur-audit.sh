#!/usr/bin/env bash
# ==============================================================================
# AUR 包安全审计入口：check / scan / verify / gate
# ==============================================================================
# 只读审计：PKGBUILD 永远只作为文本交给 aur-analyze.py，绝不 source/eval/执行。
# 退出码：0 = 审计完成（含被拦结论），2 = 用法/参数错误，3 = 审计器内部故障，
#         4 = 配置禁用审计（无 stdout，供 pkg.sh 闸门 WARN 后放行）。
# gate：0 = 审计完成（含跳过），2 = 用法/非法包名，3 = 故障（不写 TSV），
#       4 = 配置禁用（全放行并写 TSV）。2/3 均由 pkg.sh fail-closed。
# ==============================================================================

# SC2310: 在 if/|| 条件中调用函数是刻意设计（函数用返回值报告可用性），
#         此时 set -e 被 shell 禁用正是所需行为。
# SC2312: date 等仅用于生成时间戳/参数，其返回值不影响主流程。
# shellcheck disable=SC2310,SC2312
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# lib-common.sh 最后 source：其日志函数覆盖 lib-util.sh 的版本（无 TTY 时无颜色）。
# 注意：本脚本不调用 init_logging（它在 lib-util.sh 中且会劫持 EXIT trap，
# 与下面的临时目录清理 trap 冲突）；仅使用现有的 log_* / log_struct 函数。
source "${PROJECT_ROOT}/scripts/lib/lib-yaml.sh"
source "${PROJECT_ROOT}/scripts/lib/lib-util.sh"
source "${PROJECT_ROOT}/scripts/lib/lib-common.sh"

AUR_ANALYZER="${PROJECT_ROOT}/scripts/security/lib/aur-analyze.py"
CONFIG_FILE="${AUR_AUDIT_CONFIG:-${PROJECT_ROOT}/inventory/local.yaml}"
CACHE_DIR="${AUR_AUDIT_CACHE_DIR:-${HOME}/.cache/local-ops/aur-audit}"
FIXTURE_DIR="${AUR_AUDIT_FIXTURE_DIR:-}"
RPC_URL="${AUR_AUDIT_RPC_URL:-https://aur.archlinux.org/rpc/v5/info}"
REPORT_DIR="${AUR_AUDIT_REPORT_DIR:-${PROJECT_ROOT}/reports/aur-audit}"

# 安全默认值：配置段/字段缺失时采用，并始终打印 WARN。
ENABLED=true
BLOCK_SCORE=60
MAX_DEP_DEPTH=2
CACHE_TTL_HOURS=24
REQUEST_TIMEOUT=15
TRUSTED_DOMAINS="github.com,gitlab.com,aur.archlinux.org,codeberg.org"
ALLOW_LIST=()

# 运行状态（scan / --json 时日志走 stderr，保证 stdout 是纯表格或纯 JSON）。
AUR_LOG_TO_STDERR=false
AUR_TMP_DIR=""
AUR_PKGBUILD_FILE=""
AUR_SRCINFO_FILE=""
AUR_META_JSON=""
AUR_LAST_RESULT=""

# gate 运行状态：结果先攒在内存/临时文件，全部审计成功后才落到 --out。
AUR_GATE_TSV_TMP=""
AUR_GATE_LAST_RESULT=""
AUR_GATE_LAST_VERDICT=""
AUR_GATE_LAST_SCORE=0
declare -a AUR_GATE_ROWS=()
declare -a AUR_GATE_DEEP_DEPS=()
declare -A AUR_GATE_SEEN=()
declare -A AUR_GATE_DEP_BLOCKED=()   # 被拦依赖名 -> dep:<name> (declined)
declare -A AUR_GATE_SKIP_BY_DEP=()   # 顶层包名 -> 导致其被跳过的依赖原因
AUR_GATE_ROOT=""

# --- 日志包装（沿用 lib-common.sh 的 log_*，不自行发明日志实现） ---------------

aur_log_info() {
    if [[ "${AUR_LOG_TO_STDERR}" == true ]]; then
        log_info "$@" >&2
    else
        log_info "$@"
    fi
}

# WARN 永远不进入 stdout：配置禁用时必须保证 stdout 完全没有审计结果。
aur_log_warn() {
    log_warn "$@" >&2
}

aur_log_error() {
    log_error "$@" >&2
}

usage() {
    cat <<'HELP_EOF'
用法: aur-audit.sh <command> [options]
  check <pkg> [--json] [--no-cache]   审计单个 AUR 包
  scan [--json]                       审计本机已安装 AUR 包（pacman -Qm）
  verify <pkg> <old-version>          比较当前版本与旧版本
  gate --out <file> <pkg>...          装前闸门，写 TSV 到 <file> 供 pkg.sh 过滤

gate TSV 列: 包名<TAB>结论<TAB>分数<TAB>跳过原因（原因空=放行）
提示固定走 /dev/tty 且默认拒绝；--yes 不绕过。
退出码: 0=审计完成, 2=用法/非法包名, 3=审计器内部故障, 4=配置禁用审计（无 stdout）
gate 退出码: 0=审计完成（含全部跳过）, 2=用法/非法包名, 3=故障（不写 TSV）, 4=配置禁用（全放行）
verify: 0=版本未变, 1=版本已变, 2=参数/内部错误

环境变量:
  AUR_AUDIT_CONFIG      配置路径（默认 inventory/local.yaml）
  AUR_AUDIT_CACHE_DIR   缓存目录（默认 ~/.cache/local-ops/aur-audit）
  AUR_AUDIT_FIXTURE_DIR 测试夹具目录（设置后不联网、不调用 yay）
  AUR_AUDIT_RPC_URL     AUR RPC info 基础地址
  AUR_AUDIT_REPORT_DIR  报告目录（默认 reports/aur-audit）
HELP_EOF
}

# --- 配置 ---------------------------------------------------------------------

aur_config_scalar() {
    local path="$1" var="$2" default="$3" raw
    raw=$(yaml_get "${path}" "${CONFIG_FILE}" 2>/dev/null || true)
    if [[ -z "${raw}" ]]; then
        aur_log_warn "配置项 ${path} 缺失，使用安全默认值: ${default}"
        printf -v "${var}" '%s' "${default}"
    else
        printf -v "${var}" '%s' "${raw}"
    fi
}

aur_config_number() {
    local path="$1" var="$2" default="$3" raw
    raw=$(yaml_get "${path}" "${CONFIG_FILE}" 2>/dev/null || true)
    if [[ "${raw}" =~ ^[0-9]+$ ]]; then
        printf -v "${var}" '%s' "${raw}"
    else
        aur_log_warn "配置项 ${path} 缺失或非法（${raw:-<missing>}），使用安全默认值: ${default}"
        printf -v "${var}" '%s' "${default}"
    fi
}

aur_config_bool() {
    local path="$1" var="$2" default="$3" raw
    raw=$(yaml_get "${path}" "${CONFIG_FILE}" 2>/dev/null || true)
    case "${raw,,}" in
        true|yes|1) printf -v "${var}" '%s' true ;;
        false|no|0) printf -v "${var}" '%s' false ;;
        *)
            aur_log_warn "配置项 ${path} 缺失或非法（${raw:-<missing>}），使用安全默认值: ${default}"
            printf -v "${var}" '%s' "${default}"
            ;;
    esac
}

aur_load_config() {
    # lib-yaml.sh 将路径嵌入 python -c 源码，先限制字符集避免注入。
    if [[ ! "${CONFIG_FILE}" =~ ^[A-Za-z0-9_./~+-]+$ ]]; then
        aur_log_error "AUR 审计配置路径含非法字符: ${CONFIG_FILE}"
        return 3
    fi
    if [[ ! -f "${CONFIG_FILE}" ]]; then
        aur_log_warn "AUR 审计配置不存在: ${CONFIG_FILE}；使用安全默认值"
        return 0
    fi
    if ! yaml_has security.aur_audit "${CONFIG_FILE}"; then
        aur_log_warn "security.aur_audit 配置段缺失；使用安全默认值（不静默放行）"
        return 0
    fi

    aur_config_bool security.aur_audit.enabled ENABLED true
    aur_config_number security.aur_audit.block_score BLOCK_SCORE 60
    aur_config_number security.aur_audit.max_dep_depth MAX_DEP_DEPTH 2
    aur_config_number security.aur_audit.cache_ttl_hours CACHE_TTL_HOURS 24
    aur_config_number security.aur_audit.request_timeout_seconds REQUEST_TIMEOUT 15
    aur_config_scalar security.aur_audit.trusted_domains TRUSTED_DOMAINS \
        "github.com,gitlab.com,aur.archlinux.org,codeberg.org"

    local csv="" line
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        if [[ "${line}" =~ ^[A-Za-z0-9._-]+$ ]]; then
            csv+="${csv:+,}${line}"
        else
            aur_log_warn "忽略非法可信域名: ${line}"
        fi
    done < <(yaml_list security.aur_audit.trusted_domains "${CONFIG_FILE}" 2>/dev/null || true)
    if [[ -n "${csv}" ]]; then
        TRUSTED_DOMAINS="${csv}"
    else
        aur_log_warn "security.aur_audit.trusted_domains 为空或无法解析，使用安全默认值"
    fi

    ALLOW_LIST=()
    if yaml_has security.aur_audit.allow "${CONFIG_FILE}"; then
        while IFS= read -r line; do
            [[ -z "${line}" ]] && continue
            ALLOW_LIST+=("${line}")
        done < <(yaml_list security.aur_audit.allow "${CONFIG_FILE}" 2>/dev/null || true)
    else
        aur_log_warn "security.aur_audit.allow 缺失，使用安全默认值: []"
    fi
    return 0
}

# --- 包名 / 缓存 / 临时目录 -----------------------------------------------------

aur_validate_pkgname() {
    local pkg="${1:-}"
    [[ -n "${pkg}" && "${pkg}" =~ ^[A-Za-z0-9@._+~-]+$ ]]
}

aur_cache_fresh() {
    local file="$1" mtime now age
    [[ -f "${file}" ]] || return 1
    mtime=$(stat -c %Y "${file}" 2>/dev/null || printf '0')
    now=$(date +%s)
    age=$((now - mtime))
    (( age >= 0 && age < CACHE_TTL_HOURS * 3600 ))
}

aur_cleanup_tmp() {
    if [[ -n "${AUR_TMP_DIR}" && -d "${AUR_TMP_DIR}" ]]; then
        rm -rf -- "${AUR_TMP_DIR}"
    fi
    AUR_TMP_DIR=""
    AUR_PKGBUILD_FILE=""
    AUR_SRCINFO_FILE=""
    # gate 未成功提交前，临时 TSV 一律清理（fail-closed：不留下半份结果）。
    if [[ -n "${AUR_GATE_TSV_TMP}" ]]; then
        rm -f -- "${AUR_GATE_TSV_TMP}"
        AUR_GATE_TSV_TMP=""
    fi
}
trap aur_cleanup_tmp EXIT

# --- 数据源 ---------------------------------------------------------------------

aur_fetch_meta() {
    local pkg="$1" url response meta file
    AUR_META_JSON=""
    if [[ -n "${FIXTURE_DIR}" ]]; then
        file="${FIXTURE_DIR}/${pkg}.meta.json"
        if [[ ! -f "${file}" ]]; then
            aur_log_warn "夹具缺少元数据: ${file}"
            return 1
        fi
        meta=$(jq -c 'select(type == "object")' "${file}" 2>/dev/null || true)
    else
        url="${RPC_URL%/}/${pkg}"
        response=$(curl -fsSL --max-time "${REQUEST_TIMEOUT}" -- "${url}" 2>/dev/null || true)
        if [[ -z "${response}" ]]; then
            aur_log_warn "AUR RPC 无法取得 ${pkg} 的元数据"
            return 1
        fi
        meta=$(printf '%s' "${response}" \
            | jq -c '.results[0] // empty | select(type == "object")' 2>/dev/null || true)
    fi
    if [[ -z "${meta}" ]]; then
        aur_log_warn "${pkg} 的元数据为空或格式非法"
        return 1
    fi
    AUR_META_JSON="${meta}"
    return 0
}

aur_fetch_pkgbuild() {
    local pkg="$1" candidate dir
    aur_cleanup_tmp
    AUR_TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ops-aur.XXXXXX") || return 1
    # 即使拉取失败也保留一个不存在的路径：分析器据此标记 UNKNOWN_SOURCE。
    AUR_PKGBUILD_FILE="${AUR_TMP_DIR}/PKGBUILD"
    AUR_SRCINFO_FILE=""

    if [[ -n "${FIXTURE_DIR}" ]]; then
        if [[ ! -f "${FIXTURE_DIR}/${pkg}/PKGBUILD" ]]; then
            aur_log_warn "夹具缺少 PKGBUILD: ${FIXTURE_DIR}/${pkg}/PKGBUILD"
            return 1
        fi
        cp -- "${FIXTURE_DIR}/${pkg}/PKGBUILD" "${AUR_PKGBUILD_FILE}" || return 1
        if [[ -f "${FIXTURE_DIR}/${pkg}/.SRCINFO" ]]; then
            cp -- "${FIXTURE_DIR}/${pkg}/.SRCINFO" "${AUR_TMP_DIR}/.SRCINFO" || return 1
            AUR_SRCINFO_FILE="${AUR_TMP_DIR}/.SRCINFO"
        fi
        return 0
    fi

    if ! (cd "${AUR_TMP_DIR}" && yay -G "${pkg}" >/dev/null 2>&1); then
        aur_log_warn "yay -G ${pkg} 失败，源码不可审计"
        return 1
    fi
    candidate=$(find "${AUR_TMP_DIR}" -type f -name PKGBUILD -print -quit 2>/dev/null || true)
    if [[ -z "${candidate}" ]]; then
        aur_log_warn "yay -G ${pkg} 未生成 PKGBUILD，源码不可审计"
        return 1
    fi
    AUR_PKGBUILD_FILE="${candidate}"
    dir="${candidate%/*}"
    if [[ -f "${dir}/.SRCINFO" ]]; then
        AUR_SRCINFO_FILE="${dir}/.SRCINFO"
    fi
    return 0
}

# --- 审计与落盘 -----------------------------------------------------------------

aur_save_outputs() {
    # 先同时暂存两份输出，再依次提交；报告先于缓存。
    # 否则报告写失败时缓存已落地，后续运行会命中缓存"成功"却没有任何 JSON 证据。
    local pkg="$1" result="$2" cache_tmp="" report_tmp=""
    mkdir -p "${CACHE_DIR}" "${REPORT_DIR}" || return 3

    cache_tmp=$(mktemp "${CACHE_DIR}/.${pkg}.XXXXXX") || return 3
    report_tmp=$(mktemp "${REPORT_DIR}/.${pkg}.XXXXXX") || {
        rm -f -- "${cache_tmp}"
        return 3
    }
    if ! printf '%s\n' "${result}" > "${cache_tmp}" \
        || ! printf '%s\n' "${result}" > "${report_tmp}"; then
        rm -f -- "${cache_tmp}" "${report_tmp}"
        return 3
    fi

    # 报告是审计证据：必须先落地。报告提交失败时两份暂存都清掉，绝不写缓存。
    if ! mv -f -- "${report_tmp}" "${REPORT_DIR}/$(date +%F)_${pkg}.json"; then
        rm -f -- "${cache_tmp}" "${report_tmp}"
        return 3
    fi
    report_tmp=""
    # 缓存提交失败也返回 3；此时报告已保存，后续运行不会无证据地静默放行。
    if ! mv -f -- "${cache_tmp}" "${CACHE_DIR}/${pkg}.json"; then
        rm -f -- "${cache_tmp}"
        return 3
    fi
    return 0
}

aur_emit_result() {
    local pkg="$1" result="$2" as_json="$3"
    local verdict score meta_status source_status
    if [[ "${as_json}" == true ]]; then
        printf '%s\n' "${result}"
        return 0
    fi
    verdict=$(jq -r '.verdict // "UNKNOWN"' <<<"${result}")
    score=$(jq -r '.score // "-"' <<<"${result}")
    meta_status=$(jq -r '.metadata_status // "unavailable"' <<<"${result}")
    source_status=$(jq -r '.source_status // "unavailable"' <<<"${result}")
    if [[ "${AUR_LOG_TO_STDERR}" == true ]]; then
        log_struct "aur-audit" "package=${pkg}" "verdict=${verdict}" "score=${score}" \
            "metadata=${meta_status}" "source=${source_status}" >&2
    else
        log_struct "aur-audit" "package=${pkg}" "verdict=${verdict}" "score=${score}" \
            "metadata=${meta_status}" "source=${source_status}"
    fi
    jq -r '.findings[]? | "  - \(.id) [\(.severity)] \(.message)"' <<<"${result}" \
        | while IFS= read -r line; do
            aur_log_info "${line}"
        done
    return 0
}

aur_check_one() {
    local pkg="$1" as_json="${2:-false}" no_cache="${3:-false}"
    local cache_file cache_result meta_ok=true src_ok=true meta_status src_status
    local -a args=()

    AUR_LAST_RESULT=""
    AUR_META_JSON=""
    if ! aur_validate_pkgname "${pkg}"; then
        aur_log_error "invalid package name: ${pkg}"
        return 2
    fi

    cache_file="${CACHE_DIR}/${pkg}.json"
    if [[ "${no_cache}" != true ]] && aur_cache_fresh "${cache_file}"; then
        cache_result=$(jq -c 'select(type == "object")' "${cache_file}" 2>/dev/null || true)
        if [[ -n "${cache_result}" ]]; then
            aur_log_info "缓存命中: ${pkg}"
            AUR_LAST_RESULT="${cache_result}"
            aur_emit_result "${pkg}" "${cache_result}" "${as_json}"
            return 0
        fi
    fi

    aur_fetch_meta "${pkg}" || meta_ok=false
    aur_fetch_pkgbuild "${pkg}" || src_ok=false

    if [[ "${meta_ok}" == true ]]; then
        meta_status=available
    else
        meta_status=unavailable
    fi
    if [[ "${src_ok}" == true && -s "${AUR_PKGBUILD_FILE}" ]]; then
        src_status=available
    else
        src_status=unavailable
    fi

    args=(--pkgbuild "${AUR_PKGBUILD_FILE}")
    if [[ -n "${AUR_SRCINFO_FILE}" && -f "${AUR_SRCINFO_FILE}" ]]; then
        args+=(--srcinfo "${AUR_SRCINFO_FILE}")
    fi
    if [[ "${meta_ok}" == true ]]; then
        args+=(--meta "${AUR_META_JSON}")
    fi
    args+=(--trusted-domains "${TRUSTED_DOMAINS}" --block-score "${BLOCK_SCORE}")

    local raw result
    if ! raw=$(python3 "${AUR_ANALYZER}" "${args[@]}"); then
        aur_log_error "静态分析器执行失败: ${pkg}"
        return 3
    fi
    if ! result=$(jq -c \
            --arg ts "$(date -Iseconds)" \
            --arg pkg "${pkg}" \
            --arg meta_status "${meta_status}" \
            --arg src_status "${src_status}" \
            '. + {checked_at: $ts}
             | if (.package == "" or .package == null) then .package = $pkg else . end
             | .metadata_status = $meta_status
             | .source_status = $src_status' <<<"${raw}" 2>/dev/null); then
        aur_log_error "分析结果 JSON 非法: ${pkg}"
        return 3
    fi

    if ! aur_save_outputs "${pkg}" "${result}"; then
        aur_log_error "报告/缓存写入失败: ${pkg}"
        return 3
    fi
    AUR_LAST_RESULT="${result}"
    aur_emit_result "${pkg}" "${result}" "${as_json}"
    return 0
}

# --- gate：装前闸门 -------------------------------------------------------------

aur_gate_is_allowlisted() {
    local pkg="$1" item
    for item in "${ALLOW_LIST[@]}"; do
        [[ "${item}" == "${pkg}" ]] && return 0
    done
    return 1
}

# 固定提示只读 /dev/tty；stdin 非终端（含 /dev/null）一律默认拒绝。
aur_gate_confirm() {
    local pkg="$1" score="$2" fd answer
    [[ -t 0 ]] || return 1
    # 重定向必须包在子 group 里：exec 无命令时会把 2>/dev/null 永久化。
    if ! { exec {fd}<>/dev/tty; } 2>/dev/null; then
        return 1
    fi
    if ! printf '%s' "高风险包 ${pkg} (score=${score})，确认仍要安装？[y/N] " >&"${fd}"; then
        exec {fd}>&-
        return 1
    fi
    if ! IFS= read -r -u "${fd}" answer; then
        printf '\n' >&"${fd}" || true
        exec {fd}>&-
        return 1
    fi
    printf '\n' >&"${fd}" || true
    exec {fd}>&-
    answer="${answer%$'\r'}"
    answer="${answer//[[:space:]]/}"
    case "${answer,,}" in
        y|yes) return 0 ;;
        *) return 1 ;;
    esac
}

# 返回标准化后的闸门结论；UNKNOWN_SOURCE 与"双源不可达"按故障处理。
aur_gate_result_verdict() {
    local result="$1" verdict meta_status src_status
    if ! jq -e 'type == "object"' <<<"${result}" >/dev/null 2>&1; then
        aur_log_error "gate: 审计结果 JSON 非法"
        return 3
    fi
    verdict=$(jq -r '.verdict // "UNKNOWN"' <<<"${result}" 2>/dev/null || true)
    meta_status=$(jq -r '.metadata_status // "unavailable"' <<<"${result}" 2>/dev/null || true)
    src_status=$(jq -r '.source_status // "unavailable"' <<<"${result}" 2>/dev/null || true)
    if [[ "${meta_status}" == unavailable && "${src_status}" == unavailable ]]; then
        aur_log_error "gate: 元数据与源码均不可达，审计器无法完成判断"
        return 3
    fi
    if jq -e 'any(.findings[]?; .id == "UNKNOWN_SOURCE")' <<<"${result}" >/dev/null 2>&1; then
        # 规范第 90 行：JSON 保持 REVIEW，闸门按 BLOCK 要求确认。
        printf 'BLOCK'
    else
        printf '%s' "${verdict}"
    fi
}

aur_gate_audit_one() {
    local pkg="$1" rc=0 verdict score
    AUR_GATE_LAST_RESULT=""
    AUR_GATE_LAST_VERDICT=""
    AUR_GATE_LAST_SCORE=0
    AUR_META_JSON=""
    # 不能用 `if ! cmd; then rc=$?`：此时 $? 是被取反后的 0，会让审计故障被当成成功。
    aur_check_one "${pkg}" false false || rc=$?
    if (( rc != 0 )); then
        (( rc == 2 )) && rc=3   # 非法包名也按 fail-closed 处理
        aur_log_error "gate: 审计失败: ${pkg} (rc=${rc})"
        return "${rc}"
    fi
    AUR_GATE_LAST_RESULT="${AUR_LAST_RESULT}"
    verdict=$(aur_gate_result_verdict "${AUR_LAST_RESULT}") || return $?
    AUR_GATE_LAST_VERDICT="${verdict}"
    score=$(jq -r '.score // 0' <<<"${AUR_LAST_RESULT}" 2>/dev/null || true)
    [[ "${score}" =~ ^[0-9]+$ ]] || score=0
    AUR_GATE_LAST_SCORE="${score}"
    return 0
}

# 只做静态文本读取，绝不 source/eval/执行 PKGBUILD。
aur_gate_pkgbuild_dep_names() {
    local pkg="$1"
    local file="${FIXTURE_DIR}/${pkg}/PKGBUILD"
    local line chunk="" part in_array=false
    local -a parts=()
    [[ -n "${FIXTURE_DIR}" && -f "${file}" ]] || return 0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        if [[ "${in_array}" == true ]]; then
            chunk+=" ${line}"
            [[ "${line}" != *')'* ]] && continue
            in_array=false
            chunk="${chunk%%#*}"
            read -ra parts <<<"${chunk//[\'\"]/ }"
            for part in "${parts[@]}"; do
                aur_validate_pkgname "${part}" && printf '%s\n' "${part}"
            done
            chunk=""
            continue
        fi
        if [[ "${line}" =~ ^[[:space:]]*depends[[:space:]]*=[[:space:]]*\((.*)\) ]]; then
            chunk="${BASH_REMATCH[1]%%#*}"
            read -ra parts <<<"${chunk//[\'\"]/ }"
            for part in "${parts[@]}"; do
                aur_validate_pkgname "${part}" && printf '%s\n' "${part}"
            done
            chunk=""
        elif [[ "${line}" =~ ^[[:space:]]*depends[[:space:]]*=[[:space:]]*\($ ]]; then
            in_array=true
            chunk=""
        fi
    done < "${file}"
}

# meta.Depends / depends 优先；夹具元数据缺字段时回退到 PKGBUILD 的 depends=()。
aur_gate_dep_names() {
    local meta_json="$1" pkg="$2" name
    local -a found=()
    local -A seen=()
    if [[ -n "${meta_json}" ]]; then
        while IFS= read -r name; do
            name="${name%%[<>=!]*}"
            if aur_validate_pkgname "${name}"; then
                found+=("${name}")
            fi
        done < <(jq -r 'def vals: if type == "array" then .[] elif type == "string" then . else empty end;
                         [(.Depends // .depends // []) | vals] | .[]' \
            <<<"${meta_json}" 2>/dev/null || true)
    fi
    if (( ${#found[@]} == 0 )); then
        while IFS= read -r name; do
            found+=("${name}")
        done < <(aur_gate_pkgbuild_dep_names "${pkg}")
    fi
    for name in "${found[@]}"; do
        [[ -n "${seen[${name}]:-}" ]] && continue
        seen["${name}"]=1
        printf '%s\n' "${name}"
    done
}

# depth=1 为直接依赖，depth=2 为其依赖；更深仅记录到 D1 findings。
aur_gate_walk_deps() {
    local parent="$1" meta_json="$2" depth="$3"
    local -a deps=() deep=()
    local dep dep_meta dep_verdict dep_score dep_reason d
    (( depth > MAX_DEP_DEPTH )) && return 0
    mapfile -t deps < <(aur_gate_dep_names "${meta_json}" "${parent}")
    for dep in "${deps[@]}"; do
        [[ -n "${dep}" ]] || continue
        [[ -n "${AUR_GATE_SEEN[${dep}]:-}" ]] && continue
        AUR_GATE_SEEN["${dep}"]=1
        # 夹具模式用 <dep>.meta.json 判定 AUR；线上用 RPC 是否有结果判定。
        if ! aur_fetch_meta "${dep}"; then
            aur_log_info "gate: 依赖 ${dep} 无 AUR 元数据，按官方仓库依赖跳过"
            continue
        fi
        dep_meta="${AUR_META_JSON}"
        aur_gate_audit_one "${dep}" || return $?
        dep_verdict="${AUR_GATE_LAST_VERDICT}"
        dep_score="${AUR_GATE_LAST_SCORE}"
        dep_reason=""
        if [[ "${dep_verdict}" == BLOCK ]] && ! aur_gate_is_allowlisted "${dep}"; then
            if ! aur_gate_confirm "${dep}" "${dep_score}"; then
                dep_reason="declined"
            fi
        fi
        if [[ -n "${dep_reason}" ]]; then
            AUR_GATE_DEP_BLOCKED["${dep}"]="dep:${dep} (${dep_reason})"
            if [[ -n "${AUR_GATE_ROOT}" ]]; then
                local existing="${AUR_GATE_SKIP_BY_DEP[${AUR_GATE_ROOT}]:-}"
                AUR_GATE_SKIP_BY_DEP["${AUR_GATE_ROOT}"]="${existing:+${existing}, }${AUR_GATE_DEP_BLOCKED[${dep}]}"
            fi
            continue
        fi
        if (( depth < MAX_DEP_DEPTH )); then
            aur_gate_walk_deps "${dep}" "${dep_meta}" "$((depth + 1))" || return $?
        else
            mapfile -t deep < <(aur_gate_dep_names "${dep_meta}" "${dep}")
            for d in "${deep[@]}"; do
                if aur_fetch_meta "${d}"; then
                    AUR_GATE_DEEP_DEPS+=("${d}")
                fi
            done
        fi
    done
    return 0
}

# 深度 <=2 的依赖被拦截：D1 (+15) 写回顶层报告，TSV 只保留 dep:<name> 原因。
aur_gate_amend_dep_findings() {
    local pkg="$1" result="$2" reason="$3" amended
    amended=$(jq -c --arg reason "${reason}" \
        '.score = ([((.score // 0) + 15), 100] | min)
         | .verdict = "BLOCK"
         | .findings += [{id:"D1",severity:"high",
                          message:"AUR 依赖闭包中存在被拦截包: \($reason)",
                          evidence:$reason}]' <<<"${result}") || return 3
    aur_save_outputs "${pkg}" "${amended}" || return 3
    printf '%s' "${amended}"
}

# 深度 >2 的 AUR 依赖只写进顶层报告的 D1 finding，不影响 TSV。
aur_gate_amend_deep_findings() {
    local pkg="$1" result="$2" names="" d amended
    local -A seen=()
    if (( ${#AUR_GATE_DEEP_DEPS[@]} == 0 )); then
        printf '%s' "${result}"
        return 0
    fi
    for d in "${AUR_GATE_DEEP_DEPS[@]}"; do
        [[ -n "${seen[${d}]:-}" ]] && continue
        seen["${d}"]=1
        names+="${names:+,}${d}"
    done
    amended=$(jq -c --arg names "${names}" \
        '.findings += [{id:"D1",severity:"info",
                        message:"AUR 依赖深度 >2，仅提示不递归拦截: \($names)",
                        evidence:$names}]' <<<"${result}") || return 3
    aur_save_outputs "${pkg}" "${amended}" || return 3
    printf '%s' "${amended}"
}

aur_gate_process_top() {
    local pkg="$1" verdict score result meta_json reason="" emit_verdict approved=true
    AUR_GATE_DEEP_DEPS=()
    AUR_GATE_SEEN=()
    AUR_GATE_ROOT="${pkg}"
    aur_gate_audit_one "${pkg}" || return $?
    verdict="${AUR_GATE_LAST_VERDICT}"
    score="${AUR_GATE_LAST_SCORE}"
    result="${AUR_GATE_LAST_RESULT}"
    meta_json="${AUR_META_JSON}"
    if [[ -z "${meta_json}" ]]; then
        aur_fetch_meta "${pkg}" || true
        meta_json="${AUR_META_JSON}"
    fi
    emit_verdict="${verdict}"
    if [[ -n "${AUR_GATE_SKIP_BY_DEP[${pkg}]:-${AUR_GATE_DEP_BLOCKED[${pkg}]:-}}" ]]; then
        # 自身依赖被拦，或该包同时是另一个顶层包已被拦的依赖：不再提示。
        approved=false
        emit_verdict=BLOCK
        reason="${AUR_GATE_SKIP_BY_DEP[${pkg}]:-${AUR_GATE_DEP_BLOCKED[${pkg}]:-}}"
    elif aur_gate_is_allowlisted "${pkg}"; then
        emit_verdict=ALLOW
        aur_log_info "gate: ${pkg} 在 allow 白名单中，跳过确认（报告照写）"
    elif [[ "${verdict}" == BLOCK ]]; then
        if aur_gate_confirm "${pkg}" "${score}"; then
            aur_log_warn "gate: ${pkg} 经 /dev/tty 确认；TSV 保留 BLOCK 审计结论但放行"
        else
            approved=false
            reason="declined"
        fi
    fi
    if [[ "${approved}" == true ]]; then
        aur_gate_walk_deps "${pkg}" "${meta_json}" 1 || return $?
        if [[ -n "${AUR_GATE_SKIP_BY_DEP[${pkg}]:-}" ]]; then
            approved=false
            emit_verdict=BLOCK
            reason="${AUR_GATE_SKIP_BY_DEP[${pkg}]}"
            result=$(aur_gate_amend_dep_findings "${pkg}" "${result}" "${reason}") || return $?
            score=$(jq -r '.score // 0' <<<"${result}" 2>/dev/null || printf '0')
        else
            result=$(aur_gate_amend_deep_findings "${pkg}" "${result}") || return $?
        fi
    fi
    AUR_GATE_ROWS+=("$(printf '%s\t%s\t%s\t%s' "${pkg}" "${emit_verdict}" "${score}" "${reason}")")
    return 0
}

# 先写同目录临时文件，成功后再 mv：故障时不留下半份 TSV。
aur_gate_write_rows() {
    local out_file="$1" dir base row pkg verdict score reason
    dir=$(dirname -- "${out_file}")
    base=$(basename -- "${out_file}")
    mkdir -p -- "${dir}" || return 3
    AUR_GATE_TSV_TMP=$(mktemp "${dir}/.${base}.XXXXXX") || return 3
    {
        for row in "${AUR_GATE_ROWS[@]}"; do
            IFS=$'\t' read -r pkg verdict score reason <<<"${row}"
            local dep_reason="${AUR_GATE_SKIP_BY_DEP[${pkg}]:-${AUR_GATE_DEP_BLOCKED[${pkg}]:-}}"
            if [[ -n "${dep_reason}" ]]; then
                verdict=BLOCK
                reason="${dep_reason}"
            fi
            printf '%s\t%s\t%s\t%s\n' "${pkg}" "${verdict}" "${score}" "${reason}"
        done
    } > "${AUR_GATE_TSV_TMP}" || return 3
    mv -f -- "${AUR_GATE_TSV_TMP}" "${out_file}" || return 3
    AUR_GATE_TSV_TMP=""
    return 0
}

aur_gate_summary() {
    local total=${#AUR_GATE_ROWS[@]} skipped=0 row pkg verdict score reason list=""
    for row in "${AUR_GATE_ROWS[@]}"; do
        IFS=$'\t' read -r pkg verdict score reason <<<"${row}"
        reason="${AUR_GATE_SKIP_BY_DEP[${pkg}]:-${AUR_GATE_DEP_BLOCKED[${pkg}]:-${reason}}}"
        if [[ -n "${reason}" ]]; then
            skipped=$((skipped + 1))
            list+="${list:+, }${pkg}(${reason})"
        fi
    done
    if (( skipped > 0 )); then
        # log_warn（lib-common）写 stdout，供 pkg.sh 汇总；审计细节已在 stderr/JSON。
        log_warn "aur-audit gate: 跳过 ${skipped}/${total} 个 AUR 包: ${list}"
    else
        log_info "aur-audit gate: ${total} 个 AUR 包全部放行"
    fi
}

cmd_gate() {
    local out_file="" pkg
    local -a packages=()
    while (( $# > 0 )); do
        case "$1" in
            --out)
                if (( $# < 2 )); then
                    aur_log_error "gate: --out 缺少文件路径"
                    return 2
                fi
                out_file="$2"; shift 2 ;;
            --out=*) out_file="${1#*=}"; shift ;;
            --yes|--yes=*)
                aur_log_warn "gate: --yes 不绕过高风险确认，仍读 /dev/tty"
                shift ;;
            -h|--help) usage; return 0 ;;
            --)
                shift
                while (( $# > 0 )); do packages+=("$1"); shift; done ;;
            -*) aur_log_error "gate: 未知选项: $1"; return 2 ;;
            *) packages+=("$1"); shift ;;
        esac
    done
    [[ -n "${out_file}" ]] || { aur_log_error "gate: 必须指定 --out <file>"; return 2; }
    (( ${#packages[@]} > 0 )) || { aur_log_error "gate: 至少需要一个包名"; return 2; }
    for pkg in "${packages[@]}"; do
        if ! aur_validate_pkgname "${pkg}"; then
            aur_log_error "gate: invalid package name: ${pkg}"
            return 2
        fi
    done
    AUR_LOG_TO_STDERR=true
    aur_load_config || return $?

    AUR_GATE_ROWS=()
    AUR_GATE_DEEP_DEPS=()
    AUR_GATE_SEEN=()
    AUR_GATE_DEP_BLOCKED=()
    AUR_GATE_SKIP_BY_DEP=()
    AUR_GATE_ROOT=""
    if [[ "${ENABLED}" != true ]]; then
        aur_log_warn "AUR audit disabled by config (enabled: false); gate bypass: all packages approved"
        for pkg in "${packages[@]}"; do
            AUR_GATE_ROWS+=("$(printf '%s\tALLOW\t0\t' "${pkg}")")
        done
        aur_gate_write_rows "${out_file}" || return 3
        return 4
    fi

    for pkg in "${packages[@]}"; do
        aur_gate_process_top "${pkg}" || return $?
    done
    aur_gate_write_rows "${out_file}" || return 3
    aur_gate_summary
    return 0
}

# --- 子命令 ---------------------------------------------------------------------

cmd_check() {
    local pkg="" json=false no_cache=false
    while (( $# > 0 )); do
        case "$1" in
            --json) json=true; shift ;;
            --no-cache) no_cache=true; shift ;;
            -h|--help) usage; return 0 ;;
            --) shift; if (( $# > 0 )); then pkg="$1"; shift; fi ;;
            -*) aur_log_error "未知选项: $1"; return 2 ;;
            *)
                if [[ -n "${pkg}" ]]; then
                    aur_log_error "check 只接受一个包名"
                    return 2
                fi
                pkg="$1"
                shift
                ;;
        esac
    done
    if [[ -z "${pkg}" ]]; then
        aur_log_error "用法: aur-audit.sh check <pkg> [--json] [--no-cache]"
        return 2
    fi
    [[ "${json}" == true ]] && AUR_LOG_TO_STDERR=true

    # 直接调用（不能用命令替换）：配置值必须写回当前 shell 的全局变量。
    aur_load_config || return $?
    if [[ "${ENABLED}" != true ]]; then
        aur_log_warn "AUR audit disabled by config (enabled: false); no audit performed: ${pkg}"
        return 4
    fi
    aur_check_one "${pkg}" "${json}" "${no_cache}"
}

cmd_scan() {
    local json=false line name result verdict score list
    local -a results=()
    while (( $# > 0 )); do
        case "$1" in
            --json) json=true; shift ;;
            -h|--help) usage; return 0 ;;
            *) aur_log_error "未知选项: $1"; return 2 ;;
        esac
    done
    AUR_LOG_TO_STDERR=true

    # 直接调用（不能用命令替换）：配置值必须写回当前 shell 的全局变量。
    aur_load_config || return $?
    if [[ "${ENABLED}" != true ]]; then
        aur_log_warn "AUR audit disabled by config (enabled: false); no audit performed (scan)"
        return 4
    fi

    if ! list=$(pacman -Qm 2>/dev/null); then
        aur_log_error "pacman -Qm 执行失败，无法枚举已安装 AUR 包"
        return 3
    fi

    [[ "${json}" == true ]] || printf '%-32s %-10s %s\n' '包名' '结论' '分数'
    while IFS= read -r line; do
        [[ -z "${line//[[:space:]]/}" ]] && continue
        name="${line%%[[:space:]]*}"
        if aur_check_one "${name}" false false; then
            result="${AUR_LAST_RESULT}"
            verdict=$(jq -r '.verdict // "UNKNOWN"' <<<"${result}")
            score=$(jq -r '.score // "-"' <<<"${result}")
        else
            verdict=UNKNOWN
            score="-"
            result=$(jq -nc --arg pkg "${name}" --arg ts "$(date -Iseconds)" \
                '{package:$pkg,version:"",score:0,verdict:"UNKNOWN",findings:[],
                  metadata_status:"unavailable",source_status:"unavailable",checked_at:$ts}')
        fi
        results+=("${result}")
        [[ "${json}" == true ]] || printf '%-32s %-10s %s\n' "${name}" "${verdict}" "${score}"
    done <<<"${list}"

    if [[ "${json}" == true ]]; then
        printf '%s\n' "${results[@]}" | jq -s '.'
    fi
    return 0
}

cmd_verify() {
    local pkg="" old="" current=""
    while (( $# > 0 )); do
        case "$1" in
            -h|--help) usage; return 0 ;;
            --) shift; if (( $# > 0 )); then
                    [[ -z "${pkg}" ]] && pkg="$1" || old="$1"
                    shift
                fi ;;
            -*) aur_log_error "未知选项: $1"; return 2 ;;
            *)
                if [[ -z "${pkg}" ]]; then
                    pkg="$1"
                elif [[ -z "${old}" ]]; then
                    old="$1"
                else
                    aur_log_error "verify 只接受 <pkg> <old-version> 两个参数"
                    return 2
                fi
                shift
                ;;
        esac
    done
    if [[ -z "${pkg}" || -z "${old}" ]]; then
        aur_log_error "用法: aur-audit.sh verify <pkg> <old-version>"
        return 2
    fi
    if ! aur_validate_pkgname "${pkg}"; then
        aur_log_error "invalid package name: ${pkg}"
        return 2
    fi
    AUR_LOG_TO_STDERR=true

    if [[ -n "${FIXTURE_DIR}" ]]; then
        local meta_file="${FIXTURE_DIR}/${pkg}.meta.json"
        if [[ ! -f "${meta_file}" ]]; then
            aur_log_error "夹具缺少元数据: ${meta_file}"
            return 2
        fi
        current=$(jq -r '[.Version // .version // empty] | .[0] | tostring' \
            "${meta_file}" 2>/dev/null || true)
    else
        current=$(pacman -Q "${pkg}" 2>/dev/null | awk '{print $2}' || true)
    fi
    if [[ -z "${current}" ]]; then
        aur_log_error "无法取得 ${pkg} 的当前版本"
        return 2
    fi
    printf '%s\n' "${current}"
    [[ "${current}" == "${old}" ]] && return 0
    return 1
}

main() {
    parse_common_flags "$@"
    local cmd="${1:-}"
    if [[ -z "${cmd}" ]]; then
        usage >&2
        return 2
    fi
    shift
    case "${cmd}" in
        check) cmd_check "$@" ;;
        scan) cmd_scan "$@" ;;
        gate) cmd_gate "$@" ;;
        verify) cmd_verify "$@" ;;
        -h|--help|help) usage; return 0 ;;
        *) aur_log_error "未知子命令: ${cmd}"; usage >&2; return 2 ;;
    esac
}

main "$@"
