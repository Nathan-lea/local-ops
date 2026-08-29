#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"
# Load shared libraries
source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
# Simple print_result (no colors)
print_result() { local label="$1" status="$2" detail="$3"; echo "$label: $status - $detail"; }
LIB_LOADED=true
# Source security scan modules
for module in "$PROJECT_ROOT/scripts/security/scan-"*.sh; do
  [[ -f "$module" ]] && source "$module"
done
# Execute security checks (ignore non‑critical failures)
check_firewall_status || true
check_listening_ports || true
check_docker_port_exposure || true
# The following checks may be missing if their modules are absent; ignore errors.
check_vulnerabilities || true
check_file_permissions || true
check_eol_software || true
check_docker_daemon || true
check_failed_logins || true
check_current_sessions || true
check_sudo_logs || true
check_empty_passwords || true
