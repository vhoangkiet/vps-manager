# shellcheck shell=bash
# deploy/nodejs.sh - Generic Node.js deployment managed via PM2

[[ -n "${_VPSM_DEPLOY_NODEJS_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_NODEJS_LOADED=1

deploy_nodejs() {
    local project="$1"
    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root git_url git_ref app_user app_port start_script build_cmd
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"
    git_url="$(meta_get "$mfile" "GIT_URL")"
    git_ref="$(meta_get "$mfile" "GIT_REF" "main")"
    app_user="$(meta_get "$mfile" "APP_USER" "$project")"
    app_port="$(meta_get "$mfile" "APP_PORT" "3000")"
    start_script="$(meta_get "$mfile" "START_SCRIPT" "dist/index.js")"
    build_cmd="$(meta_get "$mfile" "BUILD_CMD" "")"

    local release_id
    release_id="$(vpsm_timestamp)"
    local release_dir="${project_root}/releases/${release_id}"
    local prev_dir
    prev_dir="$(deploy_current_release "$project_root")"

    vpsm_set_log_context "deploy" "nodejs" "$release_id"
    deploy_prepare_dirs "$project_root" "$app_user" || return 1
    deploy_clone_release "$git_url" "$git_ref" "$release_dir" "$app_user" || return 1

    if [[ -f "${project_root}/shared/.env" ]] && ! vpsm_is_dry_run; then
        ln -sf "${project_root}/shared/.env" "${release_dir}/.env"
    fi

    local pm
    pm="$(node_detect_package_manager "$release_dir")"
    case "$pm" in
        pnpm) sec_run_as_user "$app_user" env -C "$release_dir" pnpm install --frozen-lockfile ;;
        yarn) sec_run_as_user "$app_user" env -C "$release_dir" yarn install --frozen-lockfile ;;
        *)    sec_run_as_user "$app_user" env -C "$release_dir" npm install ;;
    esac || {
        fs_safe_rm "$release_dir" 0 || true
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "dependency install failed"
        return 1
    }

    if [[ -n "$build_cmd" ]]; then
        sec_run_as_user "$app_user" env -C "$release_dir" bash -lc "$build_cmd" || {
            fs_safe_rm "$release_dir" 0 || true
            meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "build failed"
            return 1
        }
    fi

    local node_bin
    node_bin="$(command -v node 2>/dev/null || printf '/usr/bin/node')"
    local eco_file="${project_root}/shared/ecosystem.config.js"
    vpsm_render_template "${VPSM_ROOT}/templates/pm2/nodejs.config.js" "$eco_file" \
        "PROJECT_NAME=${project}" \
        "PM2_NAME=${project}" \
        "APP_CWD=${project_root}/current" \
        "APP_SCRIPT=${start_script}" \
        "APP_ARGS=" \
        "NODE_BIN=${node_bin}" \
        "EXEC_MODE=fork" \
        "INSTANCES=1" \
        "MAX_MEMORY_RESTART=512M" \
        "APP_PORT=${app_port}" \
        "OUT_LOG=${project_root}/logs/pm2-out.log" \
        "ERR_LOG=${project_root}/logs/pm2-err.log" || return 1

    deploy_activate_release "$project_root" "$release_dir" || return 1
    pm2_as_user "$app_user" startOrReload "$eco_file" --update-env || {
        [[ -n "$prev_dir" && -d "$prev_dir" ]] && deploy_activate_release "$project_root" "$prev_dir" || true
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "pm2 reload failed"
        return 1
    }
    pm2_as_user "$app_user" save || true
    meta_record_deployment "$project" "$release_id" "success" "$git_ref" "Node.js deploy"
    deploy_prune_releases "$project_root" "${VPSM_RELEASE_KEEP:-5}"
}
