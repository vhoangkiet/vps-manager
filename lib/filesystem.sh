# shellcheck shell=bash
# lib/filesystem.sh - Atomic writes, safe symlink checks, safe deletion, permissions

[[ -n "${_VPSM_FILESYSTEM_LOADED:-}" ]] && return 0
readonly _VPSM_FILESYSTEM_LOADED=1

fs_ensure_dir() {
    local dir="$1"
    local mode="${2:-0755}"
    local owner="${3:-}"

    validate_safe_path "$dir" || {
        log_error "Refusing to create unsafe directory path: ${dir}"
        return 1
    }

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] mkdir -p -m %s %s\n' "$mode" "$dir" >&2
        return 0
    fi

    mkdir -p "$dir" || return 1
    chmod "$mode" "$dir" || return 1
    if [[ -n "$owner" ]]; then
        chown "$owner" "$dir" || return 1
    fi
}

fs_atomic_write() {
    local dst="$1"
    local content="$2"
    local mode="${3:-0644}"
    local owner="${4:-}"

    validate_safe_path "$dst" || {
        log_error "Refusing atomic write to unsafe path: ${dst}"
        return 1
    }

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Would write %s (mode %s)\n' "$dst" "$mode" >&2
        return 0
    fi

    local parent
    parent="$(dirname "$dst")"
    mkdir -p "$parent" || return 1

    local tmp_file
    tmp_file="$(mktemp "${parent}/.vpsm.tmp.XXXXXX")" || return 1
    if ! printf '%s' "$content" > "$tmp_file"; then
        rm -f "$tmp_file"
        return 1
    fi
    chmod "$mode" "$tmp_file" || { rm -f "$tmp_file"; return 1; }
    if [[ -n "$owner" ]]; then
        chown "$owner" "$tmp_file" || { rm -f "$tmp_file"; return 1; }
    fi
    mv -f "$tmp_file" "$dst"
}

fs_is_managed_file() {
    local file="$1"
    [[ -f "$file" ]] || return 1
    grep -qF "${VPSM_MANAGED_MARKER}" "$file" 2>/dev/null
}

# Remove a file or directory only after path safety and optional symlink checks
fs_safe_rm() {
    local target="$1"
    local allow_symlink="${2:-0}"

    validate_safe_path "$target" || {
        log_error "Refusing to delete unsafe path: ${target}"
        return 1
    }

    if [[ ! -e "$target" && ! -L "$target" ]]; then
        return 0
    fi

    if [[ -L "$target" && "$allow_symlink" -ne 1 ]]; then
        log_error "Refusing to delete symlink without explicit approval: ${target}"
        return 1
    fi

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] rm -rf %s\n' "$target" >&2
        return 0
    fi

    rm -rf -- "$target"
}

fs_disk_free_mb() {
    local path="${1:-/}"
    if ! vpsm_cmd_exists df; then
        printf '0\n'
        return 1
    fi
    df -Pm "$path" 2>/dev/null | awk 'NR==2 {print $4}'
}

fs_require_disk_mb() {
    local path="$1"
    local required_mb="$2"
    local free_mb
    free_mb="$(fs_disk_free_mb "$path")"
    if [[ ! "$free_mb" =~ ^[0-9]+$ ]]; then
        log_warn "Could not verify available disk space on ${path}."
        return 0
    fi
    if [[ "$free_mb" -lt "$required_mb" ]]; then
        log_error "Insufficient disk space on ${path}: ${free_mb}MB available, ${required_mb}MB required."
        return 1
    fi
    return 0
}
