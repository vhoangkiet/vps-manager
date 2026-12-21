# shellcheck shell=bash
# modules/composer.sh - Composer installation, update, and per-PHP-version execution

[[ -n "${_VPSM_MOD_COMPOSER_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_COMPOSER_LOADED=1

composer_is_installed() {
    vpsm_cmd_exists composer
}

composer_version() {
    if composer_is_installed; then
        composer --version --no-ansi 2>/dev/null | head -n1
    else
        printf 'not-installed'
    fi
}

composer_install() {
    vpsm_set_log_context "composer" "install"
    vpsm_require_root || return 1
    if ! vpsm_cmd_exists php; then
        log_error "PHP CLI must be installed before installing Composer."
        return 1
    fi
    pkg_install curl unzip git || return 1

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Download Composer installer, verify SHA-384, install to /usr/local/bin/composer\n' >&2
        return 0
    fi

    local expected sig installer="/tmp/composer-setup.php"
    expected="$(curl -fsSL https://composer.github.io/installer.sig)" || {
        log_error "Failed to fetch Composer installer signature."
        return 1
    }
    curl -fsSL -o "$installer" https://getcomposer.org/installer || {
        log_error "Failed to download Composer installer."
        return 1
    }
    sig="$(php -r "echo hash_file('sha384', '${installer}');")"
    if [[ "$expected" != "$sig" ]]; then
        rm -f "$installer"
        log_error "Composer installer signature verification failed!"
        return 1
    fi
    php "$installer" --install-dir=/usr/local/bin --filename=composer --quiet || {
        rm -f "$installer"
        log_error "Composer installation failed."
        return 1
    }
    rm -f "$installer"
    chmod 0755 /usr/local/bin/composer
    log_success "Installed $(composer_version)"
}

composer_upgrade() {
    vpsm_require_root || return 1
    composer_is_installed || { log_error "Composer is not installed."; return 1; }
    vpsm_run composer self-update || return 1
    log_success "Composer updated: $(composer_version)"
}

# Run composer as a non-root user using an explicit PHP binary
composer_run_as() {
    local user="$1"
    local php_bin="$2"
    local work_dir="$3"
    shift 3

    sec_run_as_user "$user" env -C "$work_dir" "$php_bin" /usr/local/bin/composer "$@"
}
