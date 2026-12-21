#!/usr/bin/env bash
# install.sh - Idempotent installer for VPS Manager CLI

set -u -o pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VPSM_ROOT="$REPO_DIR"
export VPSM_ROOT

source "${REPO_DIR}/lib/common.sh"
vpsm_load_config
source "${REPO_DIR}/lib/logger.sh"
source "${REPO_DIR}/lib/validator.sh"
source "${REPO_DIR}/lib/filesystem.sh"
source "${REPO_DIR}/lib/package.sh"

INSTALL_DIR="${VPSM_INSTALL_DIR:-/opt/vps-manager}"
BIN_LINK="/usr/local/bin/vps-manager"
PROFILE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) VPSM_DRY_RUN=1; shift ;;
        --profile) PROFILE="${2:-}"; shift 2 ;;
        --install-dir) INSTALL_DIR="${2:-}"; shift 2 ;;
        -h|--help)
            printf 'Usage: sudo ./install.sh [--dry-run] [--install-dir /opt/vps-manager] [--profile laravel|nextjs|nodejs|postgresql|docker|full]\n'
            exit 0
            ;;
        *) log_error "Unknown option: $1"; exit 1 ;;
    esac
done

vpsm_require_root || exit 1

vpsm_detect_os
if ! vpsm_is_supported_os; then
    log_warn "Detected OS '${OS_PRETTY_NAME}' is outside the primary tested matrix (Ubuntu 20.04-26.04, Debian 11-13)."
    if ! vpsm_confirm "Continue installation anyway?"; then
        exit 1
    fi
fi

log_info "Installing VPS Manager CLI v$(vpsm_version) to ${INSTALL_DIR}..."

# Ensure core directories
fs_ensure_dir "$INSTALL_DIR" 0755 || exit 1
fs_ensure_dir "${VPSM_CONFIG_DIR}" 0750 || exit 1
fs_ensure_dir "${VPSM_DATA_DIR}/projects" 0750 || exit 1
fs_ensure_dir "${VPSM_DATA_DIR}/history" 0750 || exit 1
fs_ensure_dir "${VPSM_LOG_DIR}" 0750 || exit 1
fs_ensure_dir "${VPSM_BACKUP_DIR}" 0700 || exit 1
fs_ensure_dir "${VPSM_LOCK_DIR}" 0755 || exit 1

if ! vpsm_is_dry_run && [[ "$REPO_DIR" != "$INSTALL_DIR" ]]; then
    cp -a "${REPO_DIR}/." "$INSTALL_DIR/" || { log_error "Failed to copy files to ${INSTALL_DIR}"; exit 1; }
fi

vpsm_run chmod +x "${INSTALL_DIR}/manager.sh" "${INSTALL_DIR}/bin/vps-manager" "${INSTALL_DIR}/install.sh" "${INSTALL_DIR}/uninstall.sh" || exit 1
vpsm_run ln -sf "${INSTALL_DIR}/bin/vps-manager" "$BIN_LINK" || exit 1

if [[ ! -f "${VPSM_CONFIG_DIR}/config.conf" ]]; then
    vpsm_run cp "${INSTALL_DIR}/config/defaults.conf" "${VPSM_CONFIG_DIR}/config.conf" || exit 1
    vpsm_run chmod 0640 "${VPSM_CONFIG_DIR}/config.conf" || true
fi

log_success "VPS Manager CLI installed! Run: vps-manager"

if [[ -n "$PROFILE" ]]; then
    log_info "Running installation profile: ${PROFILE}"
    case "$PROFILE" in
        laravel)
            vpsm_run "$BIN_LINK" nginx install
            vpsm_run "$BIN_LINK" php install "${VPSM_DEFAULT_PHP_VERSION:-8.3}"
            vpsm_run "$BIN_LINK" postgresql install "${VPSM_DEFAULT_PG_VERSION:-16}"
            vpsm_run "$BIN_LINK" ssl install
            ;;
        nextjs|nodejs)
            vpsm_run "$BIN_LINK" nginx install
            vpsm_run "$BIN_LINK" node install "${VPSM_DEFAULT_NODE_MAJOR:-22}"
            vpsm_run "$BIN_LINK" ssl install
            ;;
        postgresql)
            vpsm_run "$BIN_LINK" postgresql install "${VPSM_DEFAULT_PG_VERSION:-16}"
            ;;
        docker)
            vpsm_run "$BIN_LINK" docker install
            ;;
        full)
            vpsm_run "$BIN_LINK" nginx install
            vpsm_run "$BIN_LINK" php install "${VPSM_DEFAULT_PHP_VERSION:-8.3}"
            vpsm_run "$BIN_LINK" node install "${VPSM_DEFAULT_NODE_MAJOR:-22}"
            vpsm_run "$BIN_LINK" postgresql install "${VPSM_DEFAULT_PG_VERSION:-16}"
            vpsm_run "$BIN_LINK" docker install
            vpsm_run "$BIN_LINK" ssl install
            ;;
        *)
            log_warn "Unknown profile '${PROFILE}'. Skipping optional stack installation."
            ;;
    esac
fi
