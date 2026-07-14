#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

AUTO=0; CLEAN=0; TARGET=""; MODE="ip"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pid) MODE="pid"; TARGET="$2"; shift;;
    --clean) CLEAN=1;;
    --yes|--auto) AUTO=1;;
    -h|--help) echo "用法: $0 <IP|--pid PID> [--clean] [--yes]"; exit 0;;
    *) TARGET="$1";;
  esac; shift
done
[[ -z "$TARGET" ]] && { echo "用法: $0 <IP|--pid PID> [--clean] [--yes]"; exit 1; }
need_root

DIR="$(dirname "$0")"
IP="$TARGET"
if [[ "$MODE" == "pid" ]]; then
  IP=$(ss -plantH 2>/dev/null | grep "pid=$TARGET," | head -1 | awk '{print $(NF-1)}' | sed 's/:.*//')
  IP=${IP:-未知}
fi

echo "==================================================="
echo " 可疑连接一键处置  (目标: $TARGET  ->  IP=$IP)"
echo "==================================================="

echo "[1/3] 取证中 (抓包60s + 进程证据) ..."
"$DIR/forensics.sh" "$TARGET" 60 || echo "  取证部分失败，继续"

echo
echo "[2/3] 风险研判 ..."
total=0; detail=()
while IFS= read -r line; do
  pip=$(echo "$line" | awk '{print $5}'); pip="${pip%:*}"; pip="${pip#\[}"; pip="${pip%\]}"
  [[ "$MODE" == "ip" && "$pip" != "$TARGET" ]] && continue
  pport=$(echo "$line" | awk '{print $5}'); pport="${pport##*:}"
  pid=$(pid_from_ss "$line"); pid=${pid:-?}
  if [[ "$pid" != "?" ]]; then
    IFS='|' read -r exe user cmd < <(proc_info "$pid")
  else
    exe="?"; user="?"; cmd="?"
  fi
  IFS=$'\t' read -r sc re < <(suspicious_score "$exe" "$user" "$pport" "1")
  total=$((total + sc))
  detail+=("  PID=$pid USER=$user PORT=$pport 评分=$sc ${re:+| $re}")
  detail+=("      $exe $cmd")
done < <(ss -plantH | sed -E 's/\[([0-9a-fA-F:.]+)\]/\1/g' | grep "$IP")

echo "  综合风险评分: $total"
for d in "${detail[@]}"; do echo "$d"; done
echo "  结论: $(severity "$total")"

echo
echo "[3/3] 处置 ..."
if (( AUTO )); then
  echo "  --yes 指定，直接隔离。"
    "$DIR/isolate.sh" "$TARGET" --yes "$( ((CLEAN)) && echo --clean )"
else
  read -r -p "  确认隔离该连接 (iptables封禁 + kill进程)? [y/N] " ans
  if [[ "$ans" =~ ^[Yy]$ ]]; then
  "$DIR/isolate.sh" "$TARGET" --yes "$( ((CLEAN)) && echo --clean )"
  else
    echo "  已跳过隔离。证据已保存在 forensics-* 目录，可稍后人工处置。"
  fi
fi
