# shellcheck shell=bash
# deploy/docker.sh - Docker Compose application deployment (preserves persistent volumes)

[[ -n "${_VPSM_DEPLOY_DOCKER_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_DOCKER_LOADED=1

deploy_docker() {
    local project="$1"
    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root git_url git_ref app_user
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"
    git_url="$(meta_get "$mfile" "GIT_URL")"
    git_ref="$(meta_get "$mfile" "GIT_REF" "main")"
    app_user="$(meta_get "$mfile" "APP_USER" "$project")"

    local release_id
    release_id="$(vpsm_timestamp)"
    local app_dir="${project_root}/app"

    vpsm_set_log_context "deploy" "docker" "$release_id"
    vpsm_cmd_exists docker || { log_error "Docker is not installed."; return 1; }

    if [[ ! -d "$app_dir/.git" ]]; then
        fs_ensure_dir "$project_root" 0755 "${app_user}:${app_user}" || return 1
        deploy_clone_release "$git_url" "$git_ref" "$app_dir" "$app_user" || return 1
    else
        vpsm_run git -C "$app_dir" fetch --all --tags || return 1
        vpsm_run git -C "$app_dir" checkout "$git_ref" || return 1
        vpsm_run git -C "$app_dir" pull --ff-only origin "$git_ref" || log_warn "Could not fast-forward ${git_ref}."
    fi

    # Validate compose config before restarting
    vpsm_run docker compose -f "${app_dir}/compose.yaml" config --quiet 2>/dev/null \
        || vpsm_run docker compose --project-directory "$app_dir" config --quiet || {
        log_error "Docker Compose configuration validation failed."
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "invalid compose config"
        return 1
    }

    # Rebuild and bring up without removing volumes
    vpsm_run docker compose --project-directory "$app_dir" up -d --build || {
        log_error "Docker Compose deployment failed."
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "compose up failed"
        return 1
    }

    meta_record_deployment "$project" "$release_id" "success" "$git_ref" "Docker Compose deploy"
    log_success "Docker project '${project}' deployed (persistent volumes preserved)."
}
