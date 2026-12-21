#!/usr/bin/env bash
# uninstall.sh - Safely uninstall VPS Manager CLI without removing services/projects/databases

set -u -o pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VPSM_ROOT="$REPO_DIR"
export VPSM_ROOT

source "${REPO_DIR}/lib/common.sh"
vpsm_load_config
source "${REPO_DIR}/lib/logger.sh"
source "${REPO_DIR}/lib/validator.sh"
source "${REPO_DIR}/lib/filesystem.sh"

INSTALL_DIR="${VPSM_INSTALL_DIR:-/opt/vps-manager}"
BIN_LINK="/usr/local/bin/vps-manager"

vpsm_require_root || exit 1

if ! vpsm_confirm_exact "Uninstall VPS Manager CLI? (Nginx, PHP, Node.js, PostgreSQL, Docker, projects and databases will NOT be removed.)" "UNINSTALL VPS MANAGER"; then
    log_info "Uninstall cancelled."
    exit 0
fi

vpsm_run rm -f "$BIN_LINK" || true
if [[ -d "$INSTALL_DIR" ]]; then
    fs_safe_rm "$INSTALL_DIR" 0 || true
fi

if vpsm_confirm "Also remove configuration (${VPSM_CONFIG_DIR})? (Backups and logs are kept by default)"; then
    fs_safe_rm "$VPSM_CONFIG_DIR" 0 || true
fi

log_success "VPS Manager CLI uninstalled. Installed services, projects, logs, and backups were preserved."
