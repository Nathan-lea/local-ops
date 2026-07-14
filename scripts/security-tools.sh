#!/usr/bin/env bash
# ==============================================================================
# local-ops 本地安全工具管理脚本
# ==============================================================================
# 功能: 以 inventory/local.yaml 的 local_tools 为唯一真相源，
#       统一管理 susconn 等本地 bash 安全工具（状态校验 + 透传执行）
# 子命令: status, list, run
# ==============================================================================

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"

source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"

usage() {
    cat <<EOF
用法: $0 <命令> [参数]

命令:
  status              校验所有 local_tools 的脚本存在/可执行/shellcheck
  list                列出已声明的本地工具
  run <tool> <脚本> [args...]   以仓库绝对路径透传执行工具脚本
                      (例: $0 run susconn scan --watch)

  -h, --help          显示帮助
EOF
    exit 0
}

get_tool_names() {
    yaml_list_objects "local_tools" "name" "$INVENTORY" 2>/dev/null || true
}

get_tool_field() {
    local tool="$1" field="$2"
    python3 -c "
import yaml, sys
d = yaml.safe_load(open('$INVENTORY'))
for item in d.get('local_tools', []) or []:
    if item.get('name') == '$tool':
        v = item.get('$field')
        if isinstance(v, list):
            print(' '.join(str(x) for x in v))
        elif v is None:
            print('')
        else:
            print(v)
        break
"
}

cmd_list() {
    local names
    names=$(get_tool_names)
    if [[ -z "$names" ]]; then
        echo "inventory 中未声明任何 local_tools"
        return
    fi
    echo "已声明本地工具:"
    while IFS= read -r t; do
        [[ -z "$t" ]] && continue
        local desc path
        desc=$(get_tool_field "$t" description)
        path=$(get_tool_field "$t" path)
        printf "  - %-12s %s (路径: %s)\n" "$t" "$desc" "$path"
    done <<< "$names"
}

cmd_status() {
    local names
    names=$(get_tool_names)
    if [[ -z "$names" ]]; then
        echo "inventory 中未声明任何 local_tools"
        return
    fi
    local overall=0
    while IFS= read -r t; do
        [[ -z "$t" ]] && continue
        local dir sc_enabled scripts s f
        dir="$PROJECT_ROOT/$(get_tool_field "$t" path)"
        sc_enabled=$(get_tool_field "$t" shellcheck)
        scripts=$(get_tool_field "$t" scripts)
        echo "== $t ($dir) =="
        for s in $scripts; do
            f="$dir/$s"
            if [[ ! -f "$f" ]]; then
                echo "    [ERR ] 缺失: $f"; overall=1; continue
            fi
            if [[ -x "$f" ]]; then
                echo "    [OK  ] $s 存在且可执行"
            else
                echo "    [WARN] $s 不可执行 (建议 chmod +x)"; overall=1
            fi
            if [[ "$sc_enabled" =~ ^[Tt]rue$ ]] && command -v shellcheck >/dev/null 2>&1; then
                if shellcheck -S warning "$f" >/dev/null 2>&1; then
                    echo "    [OK  ] $s shellcheck 通过 (warning+)"
                else
                    echo "    [WARN] $s shellcheck 有 warning/error"; overall=1
                fi
            fi
        done
    done <<< "$names"
    if (( overall )); then
        echo; echo "存在非 OK 项，详见上文。"
    else
        echo; echo "全部工具检查通过。"
    fi
}

cmd_run() {
    local tool="${1:-}"; [[ -z "$tool" ]] && { echo "缺少工具名"; usage; }
    shift || true
    local script="${1:-}"; [[ -z "$script" ]] && { echo "缺少脚本名 (如 scan.sh)"; usage; }
    shift || true
    local dir
    dir="$PROJECT_ROOT/$(get_tool_field "$tool" path)"
    if [[ ! -d "$dir" ]]; then
        echo "工具目录不存在: $dir" >&2; exit 1
    fi
    local target="$dir/$script"
    if [[ ! -f "$target" ]]; then
        echo "脚本不存在: $target" >&2; exit 1
    fi
    exec "$target" "$@"
}

case "${1:-}" in
    status) cmd_status ;;
    list)   cmd_list ;;
    run)    shift; cmd_run "$@" ;;
    -h|--help) usage ;;
    *) echo "未知命令: ${1:-}"; usage ;;
esac
