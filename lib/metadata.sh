# shellcheck shell=bash
# lib/metadata.sh - Safe KEY=VALUE metadata store (never sourced or eval'd)

[[ -n "${_VPSM_METADATA_LOADED:-}" ]] && return 0
readonly _VPSM_METADATA_LOADED=1

meta_projects_dir() {
    printf '%s/projects' "${VPSM_DATA_DIR}"
}

meta_project_file() {
    local project="$1"
    printf '%s/projects/%s.meta' "${VPSM_DATA_DIR}" "$project"
}

meta_history_file() {
    local project="$1"
    printf '%s/history/%s.log' "${VPSM_DATA_DIR}" "$project"
}

meta_project_exists() {
    local project="$1"
    validate_project_name "$project" || return 1
    [[ -f "$(meta_project_file "$project")" ]]
}

# Read a single key from a metadata file safely (no source/eval)
meta_get() {
    local file="$1"
    local target_key="$2"
    local default="${3:-}"

    [[ -f "$file" ]] || { printf '%s\n' "$default"; return 0; }

    local line key value
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        if [[ "$line" =~ ^([A-Z0-9_]+)=(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            value="${BASH_REMATCH[2]}"
            if [[ "$key" == "$target_key" ]]; then
                printf '%s\n' "$value"
                return 0
            fi
        fi
    done < "$file"
    printf '%s\n' "$default"
}

# Set or update a single key atomically in a metadata file
meta_set() {
    local file="$1"
    local target_key="$2"
    local target_val="$3"

    if [[ ! "$target_key" =~ ^[A-Z0-9_]+$ ]]; then
        log_error "Invalid metadata key: ${target_key}"
        return 1
    fi
    # Disallow newlines in metadata values to prevent record injection
    if [[ "$target_val" == *$'\n'* || "$target_val" == *$'\r'* ]]; then
        log_error "Invalid newline in metadata value for ${target_key}"
        return 1
    fi

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] meta_set %s %s=%s\n' "$file" "$target_key" "$target_val" >&2
        return 0
    fi

    local dir
    dir="$(dirname "$file")"
    mkdir -p "$dir" || return 1
    chmod 0750 "$dir" 2>/dev/null || true

    local updated=0
    local out=""
    if [[ -f "$file" ]]; then
        local line key
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            if [[ "$line" =~ ^([A-Z0-9_]+)= ]]; then
                key="${BASH_REMATCH[1]}"
                if [[ "$key" == "$target_key" ]]; then
                    out+="${target_key}=${target_val}"$'\n'
                    updated=1
                    continue
                fi
            fi
            out+="${line}"$'\n'
        done < "$file"
    fi

    if [[ "$updated" -eq 0 ]]; then
        out+="${target_key}=${target_val}"$'\n'
    fi

    fs_atomic_write "$file" "$out" 0640
}

meta_list_projects() {
    local dir
    dir="$(meta_projects_dir)"
    [[ -d "$dir" ]] || return 0
    local f
    for f in "${dir}"/*.meta; do
        [[ -f "$f" ]] || continue
        basename "$f" .meta
    done | sort
}

meta_record_deployment() {
    local project="$1"
    local deploy_id="$2"
    local status="$3"
    local ref="${4:-unknown}"
    local note="${5:-}"
    local hfile
    hfile="$(meta_history_file "$project")"

    if vpsm_is_dry_run; then
        return 0
    fi
    mkdir -p "$(dirname "$hfile")" || return 1
    local ts
    ts="$(vpsm_iso_timestamp)"
    printf '%s|%s|%s|%s|%s\n' "$ts" "$deploy_id" "$status" "$ref" "${note//|//}" >> "$hfile"
}

meta_find_projects_by_kv() {
    local key="$1"
    local value="$2"
    local p val
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        val="$(meta_get "$(meta_project_file "$p")" "$key" "")"
        if [[ "$val" == "$value" ]]; then
            printf '%s\n' "$p"
        fi
    done < <(meta_list_projects)
}

meta_port_used_by_project() {
    local port="$1"
    local p val
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        val="$(meta_get "$(meta_project_file "$p")" "APP_PORT" "")"
        if [[ "$val" == "$port" ]]; then
            printf '%s\n' "$p"
            return 0
        fi
    done < <(meta_list_projects)
    return 1
}

meta_domain_used_by_project() {
    local domain="$1"
    local p val
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        val="$(meta_get "$(meta_project_file "$p")" "DOMAIN" "")"
        if [[ "$val" == "$domain" ]]; then
            printf '%s\n' "$p"
            return 0
        fi
    done < <(meta_list_projects)
    return 1
}
