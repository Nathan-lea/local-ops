#!/usr/bin/env bash
set -euo pipefail

if [[ -t 1 ]]; then
  C_R="\033[0;31m"; C_G="\033[0;32m"; C_Y="\033[0;33m"; C_0="\033[0m"
else
  C_R=""; C_G=""; C_Y=""; C_0=""
fi
c_red(){ printf "${C_R}%s${C_0}" "$1"; }
c_green(){ printf "${C_G}%s${C_0}" "$1"; }
c_yellow(){ printf "${C_Y}%s${C_0}" "$1"; }

PRIVATE_RE='^(127\.|10\.|192\.168\.|169\.254\.|0\.|100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|::1$|fe80:|fc[0-9a-f]?:|fd[0-9a-f]?:)'
SUSPECT_BIN_RE='^(/tmp/|/dev/shm/|/var/tmp/|/home/[^/]+/\.|/root/\.|/proc/|/mnt/|/run/shm/)'
C2_PORTS='4444|5555|6667|8443|9999|31337|1234|666|1080|9030|6666|4445'

is_private(){
  local ip="$1"
  ip="${ip#\[}"; ip="${ip%\]}"
  # 通配/未指定地址（监听行）视为非外部，跳过
  [[ -z "$ip" || "$ip" == "*" || "$ip" == "::" || "$ip" == "0.0.0.0" ]] && return 0
  [[ "$ip" =~ $PRIVATE_RE ]]
}
pid_from_ss(){ echo "$1" | grep -oP 'pid=\K[0-9]+' | head -n1 || true; }
proc_exe(){ readlink -f "/proc/$1/exe" 2>/dev/null || echo "?"; }
proc_info(){
  local pid="$1" exe user cmd
  exe=$(proc_exe "$pid")
  user=$(stat -c '%U' "/proc/$pid" 2>/dev/null || echo "?")
  cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | sed 's/ *$//')
  echo "$exe|$user|$cmd"
}
suspicious_score(){
  local exe="$1" user="$2" port="$3" cnt="$4" score=0 reasons=()
  [[ "$exe" =~ $SUSPECT_BIN_RE ]] && { score=$((score+3)); reasons+=("可疑目录:$exe"); }
  [[ "$user" == "root" && "$exe" != /* ]] && { score=$((score+1)); reasons+=("root路径异常"); }
  [[ "$port" =~ ^($C2_PORTS)$ ]] && { score=$((score+2)); reasons+=("C2端口:$port"); }
  (( cnt >= 5 )) && { score=$((score+2)); reasons+=("连接数=$cnt"); }
  echo -e "$score\t$(IFS=';'; echo "${reasons[*]}")"
}
severity(){ local s="$1"; if ((s>=5)); then c_red HIGH; elif ((s>=3)); then c_yellow MED; else c_green LOW; fi; }
need_root(){ ((EUID!=0)) && { echo "需要 root (EUID=$EUID)" >&2; exit 1; }; }
