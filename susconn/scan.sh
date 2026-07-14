#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

watch=0; interval=10
while [[ $# -gt 0 ]]; do
  case "$1" in
    --watch) watch=1;;
    --interval) interval="${2:-10}"; shift;;
    -h|--help) echo "用法: $0 [--watch] [--interval 秒]"; exit 0;;
    *) echo "未知参数: $1"; echo "用法: $0 [--watch] [--interval 秒]"; exit 1;;
  esac; shift
done

run(){
  echo "===== 外部连接排查 $(date) ====="
  printf "%-6s %-22s %-22s %-8s %-7s %s\n" SEV LOCAL PEER PID USER BIN/CMD
  local raw
  raw=$(ss -plantH 2>/dev/null)
  # 第一遍：统计每个进程的外连数（供多连接评分使用）
  declare -A cnt
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local pip
    pip=$(echo "$line" | awk '{print $5}'); pip="${pip%:*}"
    is_private "$pip" && continue
    local pid
    pid=$(pid_from_ss "$line"); pid=${pid:-?}
    [[ "$pid" != "?" ]] && cnt["$pid"]=$(( ${cnt["$pid"]:-0} + 1 ))
  done <<< "$raw"
  # 第二遍：评分并输出
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local peer_field local_field pip pport
    peer_field=$(echo "$line" | awk '{print $5}')
    local_field=$(echo "$line" | awk '{print $4}')
    pip="${peer_field%:*}"; pport="${peer_field##*:}"
    pip="${pip#\[}"; pip="${pip%\]}"
    is_private "$pip" && continue
    local pip_disp="$pip"
    [[ "$pip" == *:* && "$pip" != *.* ]] && pip_disp="[$pip]"
    local pid
    pid=$(pid_from_ss "$line"); pid=${pid:-?}
    local exe user cmd
    if [[ "$pid" != "?" ]]; then
      IFS='|' read -r exe user cmd < <(proc_info "$pid")
    else
      exe="?"; user="?"; cmd="?"
    fi
    local sc re
    IFS=$'\t' read -r sc re < <(suspicious_score "$exe" "$user" "$pport" "${cnt[$pid]:-1}")
    printf "%-6s %-22s %-22s %-8s %-7s %s\n" \
      "$(severity "$sc")" "${local_field}" "$pip_disp:$pport" "$pid" "$user" "$exe $cmd"
    [[ -n "$re" ]] && printf "       └─ 标记: %s\n" "$re"
  done <<< "$raw"
}

if ((watch)); then
  while true; do clear; run; echo "(每 ${interval}s 刷新, Ctrl-C 退出)"; sleep "$interval"; done
else
  run
fi
