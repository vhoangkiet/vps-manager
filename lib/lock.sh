# shellcheck shell=bash
# lib/lock.sh - File-based locking with flock and atomic mkdir fallback

[[ -n "${_VPSM_LOCK_LOADED:-}" ]] && return 0
readonly _VPSM_LOCK_LOADED=1

vpsm_lock_acquire() {
    local lock_name="$1"
    local timeout="${2:-30}"
    local lock_dir="${VPSM_LOCK_DIR:-/var/lock/vps-manager}"

    if vpsm_is_dry_run; then
        return 0
    fi

    mkdir -p "$lock_dir" 2>/dev/null || {
        log_error "Unable to create lock directory: ${lock_dir}"
        return 1
    }

    local safe_name="${lock_name//[^a-zA-Z0-9._-]/_}"
    local lock_file="${lock_dir}/${safe_name}.lock"

    if vpsm_cmd_exists flock; then
        exec 200>"$lock_file" || return 1
        if ! flock -w "$timeout" 200; then
            log_error "Could not acquire lock '${safe_name}' within ${timeout}s (another operation is running)."
            return 1
        fi
        printf '%s\n' "$$" >&200
        return 0
    fi

    # Fallback: atomic mkdir spinlock
    local lock_d="${lock_dir}/${safe_name}.lock.d"
    local elapsed=0
    while ! mkdir "$lock_d" 2>/dev/null; do
        if [[ "$elapsed" -ge "$timeout" ]]; then
            log_error "Could not acquire lock '${safe_name}' within ${timeout}s."
            return 1
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    printf '%s\n' "$$" > "${lock_d}/pid"
    return 0
}

vpsm_lock_release() {
    local lock_name="$1"
    local lock_dir="${VPSM_LOCK_DIR:-/var/lock/vps-manager}"
    local safe_name="${lock_name//[^a-zA-Z0-9._-]/_}"

    if vpsm_is_dry_run; then
        return 0
    fi

    if vpsm_cmd_exists flock; then
        flock -u 200 2>/dev/null || true
        exec 200>&- 2>/dev/null || true
        return 0
    fi

    local lock_d="${lock_dir}/${safe_name}.lock.d"
    if [[ -d "$lock_d" ]]; then
        rm -f "${lock_d}/pid"
        rmdir "$lock_d" 2>/dev/null || true
    fi
}
