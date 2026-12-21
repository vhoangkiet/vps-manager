# shellcheck shell=bash
# deploy/nextjs.sh - Next.js deployment (SSR, Standalone, Static Export)

[[ -n "${_VPSM_DEPLOY_NEXTJS_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_NEXTJS_LOADED=1

deploy_nextjs() {
    local project="$1"
    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root git_url git_ref app_user app_port mode
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"
    git_url="$(meta_get "$mfile" "GIT_URL")"
    git_ref="$(meta_get "$mfile" "GIT_REF" "main")"
    app_user="$(meta_get "$mfile" "APP_USER" "$project")"
    app_port="$(meta_get "$mfile" "APP_PORT" "3000")"
    mode="$(meta_get "$mfile" "NEXTJS_MODE" "ssr")"

    local release_id
    release_id="$(vpsm_timestamp)"
    local release_dir="${project_root}/releases/${release_id}"
    local prev_dir
    prev_dir="$(deploy_current_release "$project_root")"

    vpsm_set_log_context "deploy" "nextjs-${mode}" "$release_id"
    deploy_prepare_dirs "$project_root" "$app_user" || return 1
    fs_require_disk_mb "$project_root" 512 || return 1

    deploy_clone_release "$git_url" "$git_ref" "$release_dir" "$app_user" || return 1

    # Link shared .env (never overwrite existing)
    if [[ -f "${project_root}/shared/.env" ]] && ! vpsm_is_dry_run; then
        ln -sf "${project_root}/shared/.env" "${release_dir}/.env.production"
    fi

    local pm
    pm="$(node_detect_package_manager "$release_dir")"
    log_info "Detected package manager: ${pm} (mode: ${mode})"

    # Install dependencies according to lockfile as app_user
    case "$pm" in
        pnpm)
            sec_run_as_user "$app_user" env -C "$release_dir" pnpm install --frozen-lockfile || {
                fs_safe_rm "$release_dir" 0 || true
                meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "pnpm install failed"
                return 1
            }
            sec_run_as_user "$app_user" env -C "$release_dir" pnpm run build || {
                fs_safe_rm "$release_dir" 0 || true
                meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "pnpm build failed"
                return 1
            }
            ;;
        yarn)
            sec_run_as_user "$app_user" env -C "$release_dir" yarn install --frozen-lockfile || {
                fs_safe_rm "$release_dir" 0 || true
                meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "yarn install failed"
                return 1
            }
            sec_run_as_user "$app_user" env -C "$release_dir" yarn build || {
                fs_safe_rm "$release_dir" 0 || true
                meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "yarn build failed"
                return 1
            }
            ;;
        *)
            if [[ -f "${release_dir}/package-lock.json" ]]; then
                sec_run_as_user "$app_user" env -C "$release_dir" npm ci || {
                    fs_safe_rm "$release_dir" 0 || true
                    meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "npm ci failed"
                    return 1
                }
            else
                sec_run_as_user "$app_user" env -C "$release_dir" npm install || {
                    fs_safe_rm "$release_dir" 0 || true
                    meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "npm install failed"
                    return 1
                }
            fi
            sec_run_as_user "$app_user" env -C "$release_dir" npm run build || {
                fs_safe_rm "$release_dir" 0 || true
                meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "npm run build failed"
                return 1
            }
            ;;
    esac

    # Mode-specific preparation
    if [[ "$mode" == "static" ]]; then
        if ! vpsm_is_dry_run && [[ ! -d "${release_dir}/out" ]]; then
            log_error "Static export output directory 'out/' not found. Verify output: 'export' in next.config."
            fs_safe_rm "$release_dir" 0 || true
            meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "missing out/ dir"
            return 1
        fi
        deploy_activate_release "$project_root" "$release_dir" || return 1
        meta_record_deployment "$project" "$release_id" "success" "$git_ref" "Next.js static export"
        deploy_prune_releases "$project_root" "${VPSM_RELEASE_KEEP:-5}"
        return 0
    fi

    local app_cwd="$release_dir"
    local app_script="node_modules/next/dist/bin/next"
    local app_args="start -H 127.0.0.1 -p ${app_port}"

    if [[ "$mode" == "standalone" ]]; then
        if ! vpsm_is_dry_run; then
            if [[ ! -f "${release_dir}/.next/standalone/server.js" ]]; then
                log_error "Standalone build missing .next/standalone/server.js. Verify output: 'standalone' in next.config."
                fs_safe_rm "$release_dir" 0 || true
                meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "missing standalone server.js"
                return 1
            fi
            cp -a "${release_dir}/.next/static" "${release_dir}/.next/standalone/.next/" 2>/dev/null || true
            [[ -d "${release_dir}/public" ]] && cp -a "${release_dir}/public" "${release_dir}/.next/standalone/"
        fi
        app_cwd="${release_dir}/.next/standalone"
        app_script="server.js"
        app_args=""
    fi

    local node_bin
    node_bin="$(command -v node 2>/dev/null || printf '/usr/bin/node')"
    local eco_file="${project_root}/shared/ecosystem.config.js"
    vpsm_render_template "${VPSM_ROOT}/templates/pm2/nextjs.config.js" "$eco_file" \
        "PROJECT_NAME=${project}" \
        "PM2_NAME=${project}" \
        "APP_CWD=${project_root}/current${app_cwd#"${release_dir}"}" \
        "APP_SCRIPT=${app_script}" \
        "APP_ARGS=${app_args}" \
        "NODE_BIN=${node_bin}" \
        "EXEC_MODE=fork" \
        "INSTANCES=1" \
        "MAX_MEMORY_RESTART=512M" \
        "APP_PORT=${app_port}" \
        "OUT_LOG=${project_root}/logs/pm2-out.log" \
        "ERR_LOG=${project_root}/logs/pm2-err.log" || return 1

    deploy_activate_release "$project_root" "$release_dir" || return 1

    pm2_as_user "$app_user" startOrReload "$eco_file" --update-env || {
        log_error "PM2 reload failed!"
        if [[ -n "$prev_dir" && -d "$prev_dir" ]]; then
            deploy_activate_release "$project_root" "$prev_dir" || true
        fi
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "pm2 reload failed"
        return 1
    }
    pm2_as_user "$app_user" save || true

    if ! net_http_health_check "http://127.0.0.1:${app_port}/" 6 2 399; then
        log_error "Health check failed on port ${app_port}!"
        if [[ -n "$prev_dir" && -d "$prev_dir" ]]; then
            log_warn "Rolling back to previous release $(basename "$prev_dir")..."
            deploy_activate_release "$project_root" "$prev_dir" || true
            pm2_as_user "$app_user" reload "$project" --update-env || true
        fi
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "health check failed"
        return 1
    fi

    meta_record_deployment "$project" "$release_id" "success" "$git_ref" "Next.js ${mode} deploy"
    deploy_prune_releases "$project_root" "${VPSM_RELEASE_KEEP:-5}"
}
