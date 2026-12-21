# shellcheck shell=bash
# deploy/common.sh - Shared release-based deployment engine helpers

[[ -n "${_VPSM_DEPLOY_COMMON_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_COMMON_LOADED=1

deploy_prepare_dirs() {
    local project_root="$1"
    local app_user="$2"
    fs_ensure_dir "${project_root}/releases" 0755 "${app_user}:${app_user}" || return 1
    fs_ensure_dir "${project_root}/shared"   0750 "${app_user}:${app_user}" || return 1
    fs_ensure_dir "${project_root}/logs"     0750 "${app_user}:${app_user}" || return 1
    fs_ensure_dir "${project_root}/backups"  0700 "${app_user}:${app_user}" || return 1
}

deploy_clone_release() {
    local git_url="$1"
    local git_ref="$2"
    local release_dir="$3"
    local app_user="$4"

    validate_git_url "$git_url" || { log_error "Invalid Git URL: ${git_url}"; return 1; }
    validate_git_ref "$git_ref" || { log_error "Invalid Git ref: ${git_ref}"; return 1; }
    validate_safe_path "$release_dir" || { log_error "Invalid release dir: ${release_dir}"; return 1; }

    log_info "Cloning ${git_url} (${git_ref}) -> ${release_dir}"
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] git clone --depth 1 --branch %s %s %s\n' "$git_ref" "$git_url" "$release_dir" >&2
        return 0
    fi

    sec_run_as_user "$app_user" git clone --depth 1 --branch "$git_ref" "$git_url" "$release_dir" || {
        log_error "Git clone failed for ${git_url} (${git_ref})."
        return 1
    }
}

# Atomically switch `current` symlink to the new release directory
deploy_activate_release() {
    local project_root="$1"
    local release_dir="$2"

    local current_link="${project_root}/current"
    local tmp_link="${project_root}/.current.tmp.$$"

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] ln -sfn %s %s\n' "$release_dir" "$current_link" >&2
        return 0
    fi

    ln -s "$release_dir" "$tmp_link" || return 1
    mv -Tf "$tmp_link" "$current_link" || {
        rm -f "$tmp_link"
        return 1
    }
    log_success "Activated release: $(basename "$release_dir")"
}

deploy_current_release() {
    local project_root="$1"
    if [[ -L "${project_root}/current" ]]; then
        readlink -f "${project_root}/current" 2>/dev/null || printf ''
    fi
}

deploy_previous_release() {
    local project_root="$1"
    local cur
    cur="$(basename "$(deploy_current_release "$project_root")")"
    local prev=""
    local r
    for r in $(find "${project_root}/releases" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort); do
        local name
        name="$(basename "$r")"
        if [[ "$name" != "$cur" ]]; then
            prev="$r"
        fi
    done
    printf '%s\n' "$prev"
}

deploy_prune_releases() {
    local project_root="$1"
    local keep="${2:-${VPSM_RELEASE_KEEP:-5}}"
    validate_positive_int "$keep" || return 1
    [[ -d "${project_root}/releases" ]] || return 0

    local cur
    cur="$(deploy_current_release "$project_root")"
    local -a releases=()
    while IFS= read -r r; do
        [[ -n "$r" ]] && releases+=("$r")
    done < <(find "${project_root}/releases" -mindepth 1 -maxdepth 1 -type d | sort -r)

    local idx=0
    local dir
    for dir in "${releases[@]}"; do
        idx=$((idx + 1))
        if [[ "$idx" -le "$keep" || "$dir" == "$cur" ]]; then
            continue
        fi
        log_info "Pruning old release: $(basename "$dir")"
        fs_safe_rm "$dir" 0 || true
    done
}

deploy_rollback_release() {
    local project="$1"
    local target_release="${2:-}"

    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root
    project_root="$(meta_get "$mfile" "PROJECT_ROOT" "")"
    [[ -n "$project_root" ]] || { log_error "Project root missing in metadata for '${project}'."; return 1; }

    local target_dir=""
    if [[ -n "$target_release" ]]; then
        validate_safe_path "${project_root}/releases/${target_release}" || return 1
        target_dir="${project_root}/releases/${target_release}"
    else
        target_dir="$(deploy_previous_release "$project_root")"
    fi

    if [[ -z "$target_dir" || ! -d "$target_dir" ]]; then
        log_error "No valid previous release found to roll back to for '${project}'."
        return 1
    fi

    log_warn "Rolling back source code for '${project}' to $(basename "$target_dir") (database migrations are NOT auto-reverted)."
    deploy_activate_release "$project_root" "$target_dir" || return 1
    meta_record_deployment "$project" "$(basename "$target_dir")" "rollback" "release" "Rolled back source code"
}
