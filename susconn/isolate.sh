#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"
need_root

TARGET=""; MODE="ip"; CLEAN=0; DRY=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pid) MODE="pid"; TARGET="$2"; shift;;
    --clean) CLEAN=1;;
    --yes) DRY=0;;
    -h|--help) echo "用法: $0 <IP|--pid PID> [--clean] [--yes]"; exit 0;;
    *) TARGET="$1";;
  esac; shift
done
[[ -z "$TARGET" ]] && { echo "用法: $0 <IP|--pid PID> [--clean] [--yes]"; exit 1; }

pids=()
if [[ "$MODE" == "ip" ]]; then
  while IFS= read -r line; do
    pip=$(echo "$line" | awk '{print $5}'); pip="${pip%:*}"; pip="${pip#\[}"; pip="${pip%\]}"
    [[ "$pip" == "$TARGET" ]] && pids+=( "$(pid_from_ss "$line")" )
  done < <(ss -plantH)
else
  pids+=("$TARGET")
fi
mapfile -t pids < <(printf "%s\n" "${pids[@]}" | grep -v '^$' | sort -u)

echo "将执行以下操作:"
echo "  [网络] iptables 双向 DROP 与 $TARGET 的流量"
for p in "${pids[@]}"; do echo "  [进程] kill -9 $p  ($(proc_exe "$p"))"; done
((CLEAN)) && echo "  [清理] 清理持久化(cron / systemd / ssh 公钥) —— 逐项需人工确认"

if ((DRY)); then
  echo -e "\n[DRY-RUN] 仅预览，未做任何改动。加 --yes 真正执行。"
  exit 0
fi

if [[ "$MODE" == "ip" ]]; then
  if [[ "$TARGET" == *:* ]]; then
    ip6tables -I INPUT  -s "$TARGET" -j DROP
    ip6tables -I OUTPUT -d "$TARGET" -j DROP
    echo "已封禁 $TARGET (ip6tables INPUT/OUTPUT DROP)"
  else
    iptables -I INPUT  -s "$TARGET" -j DROP
    iptables -I OUTPUT -d "$TARGET" -j DROP
    echo "已封禁 $TARGET (iptables INPUT/OUTPUT DROP)"
  fi
fi
for p in "${pids[@]}"; do
  if kill -9 "$p" 2>/dev/null; then echo "killed $p"; else echo "无法 kill $p (进程可能已退出)"; fi
done
if ((CLEAN)); then
  echo "请人工复核并清理持久化:"
  echo "  crontab -l ; crontab -r (谨慎)"
  echo "  systemctl list-units --type=service --state=running"
  echo "  ls -l /etc/systemd/system/ /etc/rc.local"
  echo "  审查 ~/.ssh/authorized_keys 中陌生公钥"
fi
