# shellcheck shell=bash
# deploy/static.sh - Static / React / Vue / Vite deployment (served directly by Nginx, no PM2)

[[ -n "${_VPSM_DEPLOY_STATIC_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_STATIC_LOADED=1

deploy_static() {
    local project="$1"
    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root git_url git_ref app_user build_cmd output_dir
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"
    git_url="$(meta_get "$mfile" "GIT_URL")"
    git_ref="$(meta_get "$mfile" "GIT_REF" "main")"
    app_user="$(meta_get "$mfile" "APP_USER" "$project")"
    build_cmd="$(meta_get "$mfile" "BUILD_CMD" "")"
    output_dir="$(meta_get "$mfile" "OUTPUT_DIR" "dist")"

    local release_id
    release_id="$(vpsm_timestamp)"
    local release_dir="${project_root}/releases/${release_id}"

    vpsm_set_log_context "deploy" "static" "$release_id"
    deploy_prepare_dirs "$project_root" "$app_user" || return 1
    deploy_clone_release "$git_url" "$git_ref" "$release_dir" "$app_user" || return 1

    if [[ -n "$build_cmd" && -f "${release_dir}/package.json" ]]; then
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
        sec_run_as_user "$app_user" env -C "$release_dir" bash -lc "$build_cmd" || {
            fs_safe_rm "$release_dir" 0 || true
            meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "static build failed"
            return 1
        }
    fi

    if ! vpsm_is_dry_run && [[ ! -d "${release_dir}/${output_dir}" && "$output_dir" != "." ]]; then
        log_error "Output directory '${output_dir}' not found after build."
        fs_safe_rm "$release_dir" 0 || true
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "missing output dir"
        return 1
    fi

    deploy_activate_release "$project_root" "$release_dir" || return 1
    meta_record_deployment "$project" "$release_id" "success" "$git_ref" "Static deploy"
    deploy_prune_releases "$project_root" "${VPSM_RELEASE_KEEP:-5}"
}
