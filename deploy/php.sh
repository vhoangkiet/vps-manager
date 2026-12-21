# shellcheck shell=bash
# deploy/php.sh - Plain PHP release-based deployment

[[ -n "${_VPSM_DEPLOY_PHP_LOADED:-}" ]] && return 0
readonly _VPSM_DEPLOY_PHP_LOADED=1

deploy_php() {
    local project="$1"
    local mfile
    mfile="$(meta_project_file "$project")"
    local project_root git_url git_ref app_user php_ver
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"
    git_url="$(meta_get "$mfile" "GIT_URL")"
    git_ref="$(meta_get "$mfile" "GIT_REF" "main")"
    app_user="$(meta_get "$mfile" "APP_USER" "$project")"
    php_ver="$(meta_get "$mfile" "PHP_VERSION" "${VPSM_DEFAULT_PHP_VERSION:-8.3}")"

    local release_id
    release_id="$(vpsm_timestamp)"
    local release_dir="${project_root}/releases/${release_id}"
    local php_bin="/usr/bin/php${php_ver}"
    [[ -x "$php_bin" ]] || php_bin="/usr/bin/php"

    vpsm_set_log_context "deploy" "php" "$release_id"
    deploy_prepare_dirs "$project_root" "$app_user" || return 1
    deploy_clone_release "$git_url" "$git_ref" "$release_dir" "$app_user" || return 1

    if [[ -f "${release_dir}/composer.json" ]]; then
        composer_run_as "$app_user" "$php_bin" "$release_dir" install --no-dev --optimize-autoloader --no-interaction || {
            fs_safe_rm "$release_dir" 0 || true
            meta_record_deployment "$project" "$release_id" "failed" "$git_ref" "composer install failed"
            return 1
        }
    fi

    deploy_activate_release "$project_root" "$release_dir" || return 1
    svc_is_active "php${php_ver}-fpm" && svc_action reload "php${php_ver}-fpm" || true
    meta_record_deployment "$project" "$release_id" "success" "$git_ref" "PHP deploy"
    deploy_prune_releases "$project_root" "${VPSM_RELEASE_KEEP:-5}"
}
