# shellcheck shell=bash
# lib/package.sh - APT package management helpers

[[ -n "${_VPSM_PACKAGE_LOADED:-}" ]] && return 0
readonly _VPSM_PACKAGE_LOADED=1

_VPSM_APT_UPDATED=0

pkg_is_installed() {
    local pkg="$1"
    dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed"
}

pkg_exists_in_apt() {
    local pkg="$1"
    local candidate
    candidate="$(apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/ {print $2}')"
    [[ -n "$candidate" && "$candidate" != "(none)" ]]
}

pkg_installed_version() {
    local pkg="$1"
    dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || printf ''
}

pkg_update() {
    local force="${1:-0}"
    if [[ "$force" -eq 0 && "${_VPSM_APT_UPDATED}" -eq 1 ]]; then
        return 0
    fi
    vpsm_require_root || return 1
    log_info "Updating APT package index..."
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] apt-get update\n' >&2
        _VPSM_APT_UPDATED=1
        return 0
    fi
    DEBIAN_FRONTEND=noninteractive apt-get update -o Acquire::Retries=3 || {
        log_error "Failed to update APT package index."
        return 1
    }
    _VPSM_APT_UPDATED=1
}

pkg_install() {
    local -a pkgs=("$@")
    [[ ${#pkgs[@]} -gt 0 ]] || return 0
    vpsm_require_root || return 1
    pkg_update || return 1

    log_info "Installing packages: ${pkgs[*]}"
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] apt-get install -y --no-install-recommends %s\n' "${pkgs[*]}" >&2
        return 0
    fi
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}" || {
        log_error "Failed to install packages: ${pkgs[*]}"
        return 1
    }
}

pkg_upgrade_packages() {
    local -a pkgs=("$@")
    [[ ${#pkgs[@]} -gt 0 ]] || return 0
    vpsm_require_root || return 1
    pkg_update 1 || return 1

    log_info "Upgrading packages: ${pkgs[*]}"
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] apt-get install --only-upgrade -y %s\n' "${pkgs[*]}" >&2
        return 0
    fi
    DEBIAN_FRONTEND=noninteractive apt-get install --only-upgrade -y "${pkgs[@]}" || {
        log_error "Failed to upgrade packages: ${pkgs[*]}"
        return 1
    }
}

pkg_remove() {
    local -a pkgs=("$@")
    [[ ${#pkgs[@]} -gt 0 ]] || return 0
    vpsm_require_root || return 1

    log_info "Removing packages: ${pkgs[*]}"
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] apt-get remove -y %s\n' "${pkgs[*]}" >&2
        return 0
    fi
    DEBIAN_FRONTEND=noninteractive apt-get remove -y "${pkgs[@]}" || {
        log_error "Failed to remove packages: ${pkgs[*]}"
        return 1
    }
}

pkg_count_upgradable() {
    if ! vpsm_cmd_exists apt; then
        printf '0'
        return 0
    fi
    apt list --upgradable 2>/dev/null | grep -c '/' || true
}
