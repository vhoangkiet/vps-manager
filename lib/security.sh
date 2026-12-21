# shellcheck shell=bash
# lib/security.sh - User/group isolation, command execution as app user, secret generation

[[ -n "${_VPSM_SECURITY_LOADED:-}" ]] && return 0
readonly _VPSM_SECURITY_LOADED=1

sec_user_exists() {
    id -u "$1" >/dev/null 2>&1
}

sec_group_exists() {
    getent group "$1" >/dev/null 2>&1
}

sec_create_app_user() {
    local user="$1"
    local home_dir="${2:-/home/${user}}"

    validate_username "$user" || {
        log_error "Invalid application username: ${user}"
        return 1
    }

    if sec_user_exists "$user"; then
        log_info "User '${user}' already exists."
        return 0
    fi

    vpsm_require_root || return 1
    log_info "Creating isolated application user '${user}'..."
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] useradd -r -m -d %s -s /bin/bash %s\n' "$home_dir" "$user" >&2
        return 0
    fi

    useradd --system --create-home --home-dir "$home_dir" --shell /bin/bash "$user" || {
        log_error "Failed to create user '${user}'."
        return 1
    }
    chmod 0750 "$home_dir" 2>/dev/null || true
    log_success "Created application user '${user}'."
}

# Run a command safely as a non-root user (never uses eval)
sec_run_as_user() {
    local user="$1"
    shift
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] (as %s) %s\n' "$user" "$*" >&2
        return 0
    fi
    if [[ "$(id -un)" == "$user" ]]; then
        "$@"
    elif vpsm_cmd_exists runuser; then
        runuser -u "$user" -- "$@"
    elif vpsm_cmd_exists sudo; then
        sudo -u "$user" -H -- "$@"
    else
        log_error "Neither runuser nor sudo is available to switch to user '${user}'."
        return 1
    fi
}

# Generate cryptographically strong random password / secret (alphanumeric)
sec_generate_password() {
    local length="${1:-32}"
    if vpsm_cmd_exists openssl; then
        openssl rand -base64 "$((length * 2))" | tr -dc 'A-Za-z0-9' | head -c "$length"
        printf '\n'
    elif [[ -r /dev/urandom ]]; then
        LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c "$length"
        printf '\n'
    else
        log_error "No secure random generator available."
        return 1
    fi
}

sec_protect_secret_file() {
    local file="$1"
    local owner="${2:-}"
    [[ -f "$file" ]] || return 1
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] chmod 0640 %s\n' "$file" >&2
        return 0
    fi
    chmod 0640 "$file" || return 1
    if [[ -n "$owner" ]]; then
        chown "$owner" "$file" || return 1
    fi
}
