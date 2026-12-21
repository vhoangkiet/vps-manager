# shellcheck shell=bash
# lib/backup.sh - Timestamped file/directory backups, validation, and retention

[[ -n "${_VPSM_BACKUP_LOADED:-}" ]] && return 0
readonly _VPSM_BACKUP_LOADED=1

backup_file() {
    local src="$1"
    local category="${2:-configs}"

    [[ -f "$src" ]] || return 0
    validate_safe_path "$src" || {
        log_warn "Skipping backup of unsafe path: ${src}"
        return 1
    }

    local ts
    ts="$(vpsm_timestamp)"
    local base
    base="$(basename "$src")"
    local dst_dir="${VPSM_BACKUP_DIR}/${category}"
    local dst="${dst_dir}/${base}.${ts}.bak"

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Backup %s -> %s\n' "$src" "$dst" >&2
        printf '%s\n' "$dst"
        return 0
    fi

    mkdir -p "$dst_dir" || return 1
    chmod 0700 "${VPSM_BACKUP_DIR}" "$dst_dir" 2>/dev/null || true
    cp -a "$src" "$dst" || {
        log_error "Failed to backup ${src} to ${dst}"
        return 1
    }
    chmod 0600 "$dst" 2>/dev/null || true
    log_debug "Backed up ${src} -> ${dst}"
    printf '%s\n' "$dst"
}

backup_directory_tar() {
    local src_dir="$1"
    local name="$2"
    local category="${3:-archives}"

    [[ -d "$src_dir" ]] || {
        log_error "Directory not found for backup: ${src_dir}"
        return 1
    }

    local ts
    ts="$(vpsm_timestamp)"
    local dst_dir="${VPSM_BACKUP_DIR}/${category}"
    local dst="${dst_dir}/${name}_${ts}.tar.gz"

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Archive %s -> %s\n' "$src_dir" "$dst" >&2
        printf '%s\n' "$dst"
        return 0
    fi

    mkdir -p "$dst_dir" || return 1
    chmod 0700 "${VPSM_BACKUP_DIR}" "$dst_dir" 2>/dev/null || true
    tar -czf "$dst" -C "$(dirname "$src_dir")" "$(basename "$src_dir")" || {
        rm -f "$dst"
        log_error "Failed to create backup archive: ${dst}"
        return 1
    }
    chmod 0600 "$dst" 2>/dev/null || true
    backup_verify_file "$dst" || return 1
    log_success "Backup created: ${dst}"
    printf '%s\n' "$dst"
}

backup_verify_file() {
    local file="$1"
    [[ -f "$file" && -s "$file" ]] || {
        log_error "Backup file is missing or empty: ${file}"
        return 1
    }
    case "$file" in
        *.tar.gz|*.tgz)
            tar -tzf "$file" >/dev/null 2>&1 || {
                log_error "Backup tar archive is corrupted: ${file}"
                return 1
            }
            ;;
        *.gz)
            gzip -t "$file" >/dev/null 2>&1 || {
                log_error "Backup gzip file is corrupted: ${file}"
                return 1
            }
            ;;
    esac
    return 0
}

backup_restore_file() {
    local backup_path="$1"
    local dst="$2"

    [[ -f "$backup_path" ]] || {
        log_error "Backup file not found: ${backup_path}"
        return 1
    }
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Restore %s -> %s\n' "$backup_path" "$dst" >&2
        return 0
    fi
    cp -a "$backup_path" "$dst" || {
        log_error "Failed to restore ${backup_path} -> ${dst}"
        return 1
    }
    log_info "Restored ${backup_path} -> ${dst}"
}

backup_prune_old() {
    local category="$1"
    local days="${2:-${VPSM_BACKUP_RETENTION_DAYS:-14}}"
    local target_dir="${VPSM_BACKUP_DIR}/${category}"

    [[ -d "$target_dir" ]] || return 0
    validate_positive_int "$days" || return 1

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Would prune backups older than %s days in %s\n' "$days" "$target_dir" >&2
        return 0
    fi

    find "$target_dir" -type f -mtime "+${days}" -delete
    log_info "Pruned backups older than ${days} days in ${target_dir}."
}
