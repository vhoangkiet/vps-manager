# shellcheck shell=bash
# deploy/laravel.sh - Laravel release-based deployment (no auto-migrate / no destructive DB commands)

[[ -n "${_VPSM_DEPLOY_LARAVEL_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_LARAVEL_LOADED=1

deploy_laravel() {
    local project="$1"
    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root git_url git_ref app_user php_ver domain
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"
    git_url="$(meta_get "$mfile" "GIT_URL")"
    git_ref="$(meta_get "$mfile" "GIT_REF" "main")"
    app_user="$(meta_get "$mfile" "APP_USER" "$project")"
    php_ver="$(meta_get "$mfile" "PHP_VERSION" "${VPSM_DEFAULT_PHP_VERSION:-8.3}")"
    domain="$(meta_get "$mfile" "DOMAIN")"

    local php_bin="/usr/bin/php${php_ver}"
    [[ -x "$php_bin" ]] || php_bin="/usr/bin/php"

    local release_id
    release_id="$(vpsm_timestamp)"
    local release_dir="${project_root}/releases/${release_id}"
    local prev_dir
    prev_dir="$(deploy_current_release "$project_root")"

    vpsm_set_log_context "deploy" "laravel" "$release_id"
    deploy_prepare_dirs "$project_root" "$app_user" || return 1
    fs_require_disk_mb "$project_root" 256 || return 1

    deploy_clone_release "$git_url" "$git_ref" "$release_dir" "$app_user" || return 1

    # Shared .env (never overwrite existing)
    if [[ ! -f "${project_root}/shared/.env" ]]; then
        if [[ -f "${release_dir}/.env.example" ]] && ! vpsm_is_dry_run; then
            cp "${release_dir}/.env.example" "${project_root}/shared/.env"
            sec_protect_secret_file "${project_root}/shared/.env" "${app_user}:${app_user}"
        fi
    fi
    if ! vpsm_is_dry_run; then
        mkdir -p "${project_root}/shared/storage/app/public" \
                 "${project_root}/shared/storage/framework/cache" \
                 "${project_root}/shared/storage/framework/sessions" \
                 "${project_root}/shared/storage/framework/views" \
                 "${project_root}/shared/storage/logs"
        chown -R "${app_user}:${app_user}" "${project_root}/shared/storage"
        rm -rf "${release_dir}/storage"
        ln -s "${project_root}/shared/storage" "${release_dir}/storage"
        [[ -f "${project_root}/shared/.env" ]] && ln -sf "${project_root}/shared/.env" "${release_dir}/.env"
    fi

    # Install PHP dependencies as non-root application user
    composer_run_as "$app_user" "$php_bin" "$release_dir" install --no-dev --prefer-dist --optimize-autoloader --no-interaction || {
        log_error "Composer install failed; keeping active release unchanged."
        fs_safe_rm "$release_dir" 0 || true
        meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "composer install failed"
        return 1
    }

    if ! vpsm_is_dry_run; then
        chown -R "${app_user}:${app_user}" "$release_dir"
        chmod -R u+rwX,g+rwX "${release_dir}/bootstrap/cache" "${project_root}/shared/storage" 2>/dev/null || true

        # Generate APP_KEY only on fresh install when empty
        if [[ -f "${project_root}/shared/.env" ]] && grep -qE '^APP_KEY=[[:space:]]*$' "${project_root}/shared/.env"; then
            sec_run_as_user "$app_user" env -C "$release_dir" "$php_bin" artisan key:generate --force || true
        fi

        sec_run_as_user "$app_user" env -C "$release_dir" "$php_bin" artisan storage:link 2>/dev/null || true
        sec_run_as_user "$app_user" env -C "$release_dir" "$php_bin" artisan config:cache || true
        sec_run_as_user "$app_user" env -C "$release_dir" "$php_bin" artisan route:cache || true
        sec_run_as_user "$app_user" env -C "$release_dir" "$php_bin" artisan view:cache || true
    fi

    deploy_activate_release "$project_root" "$release_dir" || return 1

    # Reload PHP-FPM cleanly
    if svc_is_active "php${php_ver}-fpm"; then
        svc_action reload "php${php_ver}-fpm" || true
    fi

    # Health check if domain configured
    if [[ -n "$domain" && ! $(vpsm_is_dry_run; echo $?) -eq 0 ]]; then
        if ! net_http_health_check "http://127.0.0.1/" 3 2 499; then
            log_warn "Health check returned unexpected status; review application logs."
        fi
    fi

    log_info "Note: Database migrations are NOT run automatically. Run 'php artisan migrate --force' explicitly when ready."
    meta_record_deployment "$project" "$release_id" "success" "$git_ref" "Laravel deploy"
    deploy_prune_releases "$project_root" "${VPSM_RELEASE_KEEP:-5}"
    [[ -n "$prev_dir" ]] && log_info "Previous release available for rollback: $(basename "$prev_dir")"
}
