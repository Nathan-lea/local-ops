#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"
# Load shared libraries
source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
# Simple print_result (no colors) for compatibility
print_result() {
  local label="$1" status="$2" detail="$3"
  echo "$label: $status - $detail"
}
# Mark libraries as loaded for health modules
LIB_LOADED=true
# Source health check modules
for module in "$PROJECT_ROOT/scripts/health/check-"*.sh; do
  [[ -f "$module" ]] && source "$module"
done
# Execute checks (ignore non‑critical failures)
check_disk_usage || true
check_smart || true
check_cpu_load || true
check_cpu_temp || true
check_cpu_freq || true
check_memory || true
check_docker_engine || true
check_docker_containers || true
check_docker_disk || true
check_services || true
check_orphans || true
check_pacnew || true
