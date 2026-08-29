#!/usr/bin/env bash
set -euo pipefail
if [[ -t 1 ]]; then
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  NC='\033[0m'
else
  RED=''
  GREEN=''
  YELLOW=''
  BLUE=''
  NC=''
fi
log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
log_struct() {
  local tag="${1:-local-ops}"; shift
  local payload=''
  for kv in "$@"; do
    payload+="${payload:+, }${kv}"
  done
  echo "${tag}: { ${payload} }"
}
error_trap() {
  local rc=$?
  local line=${BASH_LINENO[0]:-?}
  local cmd=${BASH_COMMAND:-?}
  log_error "Error (code=${rc}) at ${BASH_SOURCE[1]}:${line} – \"${cmd}\""
  log_struct "local-ops-error" "code=${rc}" "file=${BASH_SOURCE[1]}" "line=${line}" "cmd=${cmd}"
  exit $rc
}
trap error_trap ERR
print_help() {
  local script=$(basename "$0")
  cat <<HELP_EOF
Usage: ${script} <command> [options]
  -h, --help   Show this help message and exit
HELP_EOF
}
parse_common_flags() {
  while (( "$#" )); do
    case "$1" in
      -h|--help) print_help; exit 0 ;;
      *) break ;;
    esac
  done
}
