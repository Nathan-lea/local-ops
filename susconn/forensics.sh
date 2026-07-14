#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"
need_root

TARGET="${1:-}"; [[ -z "$TARGET" ]] && { echo "用法: $0 <pid|IP> [抓包秒数=60]"; exit 1; }
DUR="${2:-60}"
OUT="forensics-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"

IP="$TARGET"
if [[ "$TARGET" =~ ^[0-9]+$ ]]; then
  IP=$(ss -plantH 2>/dev/null | grep "pid=$TARGET," | head -1 | awk '{print $(NF-1)}' | sed 's/:.*//')
  [[ -z "$IP" ]] && IP=$(ss -plantH 2>/dev/null | grep "pid=$TARGET" | head -1 | awk '{print $(NF-1)}' | sed 's/:.*//')
fi
IP="${IP#\[}"; IP="${IP%\]}"

echo "抓包 ${DUR}s -> $OUT/$IP.pcap"
timeout "$DUR" tcpdump -nn -i any "host $IP" -w "$OUT/$IP.pcap" & TPID=$!
sleep 1

{
  echo "# 取证报告 $(date)"
  echo "目标参数: $TARGET  (解析IP=$IP)"
  echo
  echo "## 1. 相关连接"
  ss -plantH | sed -E 's/\[([0-9a-fA-F:.]+)\]/\1/g' | grep "$IP" || echo "当前无连接"
  echo
  echo "## 2. 进程取证"
  for p in $(ss -plantH 2>/dev/null | sed -E 's/\[([0-9a-fA-F:.]+)\]/\1/g' | grep "$IP" | grep -oP 'pid=\K[0-9]+' | sort -u); do
    echo "### PID=$p"
    echo "  exe   : $(proc_exe "$p")"
    echo "  sha256: $(sha256sum "$(proc_exe "$p")" 2>/dev/null | awk '{print $1}')"
    echo "  cmd   : $(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null)"
    echo "  user  : $(stat -c '%U' /proc/$p 2>/dev/null)"
    echo "  cwd   : $(readlink /proc/$p/cwd 2>/dev/null)"
    echo "  start : $(stat -c '%y' /proc/$p 2>/dev/null)"
    echo "  open files (lsof):"; lsof -p "$p" 2>/dev/null | head -20
    echo "  fd:"; ls -l /proc/$p/fd 2>/dev/null | head -20
    echo
  done
  echo "## 3. 持久化排查"
  echo "  crontab (root):"; crontab -l 2>/dev/null || echo "    无"
  echo "  systemd 用户服务: "; systemctl list-unit-files --type=service 2>/dev/null | grep -i enabled | head
  echo "  ssh 公钥:"; ls -l ~/.ssh/authorized_keys 2>/dev/null || echo "    无"
} > "$OUT/report.md"

wait "$TPID" 2>/dev/null || true
echo "完成。"
echo "  报告: $OUT/report.md"
echo "  抓包: $OUT/$IP.pcap"
