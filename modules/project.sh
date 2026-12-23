# shellcheck shell=bash
# modules/project.sh - Project lifecycle, creation, deploy, rollback, history, removal

[[ -n "${_VPSM_MOD_PROJECT_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_PROJECT_LOADED=1

project_list() {
    printf '%-20s %-12s %-28s %-8s %-10s\n' "PROJECT" "TYPE" "DOMAIN" "PORT" "USER"
    menu_divider
    local p mfile ptype domain port user found=0
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        found=1
        mfile="$(meta_project_file "$p")"
        ptype="$(meta_get "$mfile" "TYPE" "unknown")"
        domain="$(meta_get "$mfile" "DOMAIN" "-")"
        port="$(meta_get "$mfile" "APP_PORT" "-")"
        user="$(meta_get "$mfile" "APP_USER" "-")"
        printf '%-20s %-12s %-28s %-8s %-10s\n' "$p" "$ptype" "$domain" "$port" "$user"
    done < <(meta_list_projects)
    [[ "$found" -eq 0 ]] && printf 'No projects registered yet.\n'
    return 0
}

project_create() {
    local ptype="$1"
    local name="$2"
    local domain="$3"
    local git_url="$4"
    local git_ref="${5:-main}"
    local runtime_opt="${6:-}"
    local app_port="${7:-}"

    vpsm_set_log_context "project" "create"
    validate_project_name "$name" || { log_error "Invalid project name: ${name}"; return 1; }
    validate_domain "$domain" || { log_error "Invalid domain: ${domain}"; return 1; }
    validate_git_url "$git_url" || { log_error "Invalid Git URL: ${git_url}"; return 1; }
    validate_git_ref "$git_ref" || { log_error "Invalid Git ref: ${git_ref}"; return 1; }

    if meta_project_exists "$name"; then
        log_error "Project '${name}' already exists."
        return 1
    fi

    local dup_dom
    dup_dom="$(meta_domain_used_by_project "$domain" || true)"
    if [[ -n "$dup_dom" ]]; then
        log_error "Domain '${domain}' is already assigned to project '${dup_dom}'."
        return 1
    fi

    if [[ -n "$app_port" ]]; then
        validate_unprivileged_port "$app_port" || { log_error "Invalid app port: ${app_port} (must be 1024-65535)"; return 1; }
        local dup_port
        dup_port="$(meta_port_used_by_project "$app_port" || true)"
        if [[ -n "$dup_port" ]]; then
            log_error "Port ${app_port} is already assigned to project '${dup_port}'."
            return 1
        fi
    fi

    local project_root="${VPSM_PROJECTS_ROOT%/}/${name}"
    local app_user="app_${name,,}"
    app_user="${app_user//[^a-z0-9_]/_}"
    app_user="${app_user:0:32}"

    sec_create_app_user "$app_user" "$project_root" || return 1
    fs_ensure_dir "$project_root" 0755 "${app_user}:${app_user}" || return 1

    local mfile
    mfile="$(meta_project_file "$name")"
    meta_set "$mfile" "NAME" "$name" || return 1
    meta_set "$mfile" "TYPE" "$ptype" || return 1
    meta_set "$mfile" "DOMAIN" "$domain" || return 1
    meta_set "$mfile" "GIT_URL" "$git_url" || return 1
    meta_set "$mfile" "GIT_REF" "$git_ref" || return 1
    meta_set "$mfile" "PROJECT_ROOT" "$project_root" || return 1
    meta_set "$mfile" "APP_USER" "$app_user" || return 1
    meta_set "$mfile" "CREATED_AT" "$(vpsm_iso_timestamp)" || return 1

    case "$ptype" in
        laravel)
            local php_ver="${runtime_opt:-${VPSM_DEFAULT_PHP_VERSION:-8.3}}"
            validate_php_version "$php_ver" || return 1
            meta_set "$mfile" "PHP_VERSION" "$php_ver" || return 1
            php_create_pool "$name" "$php_ver" "$app_user" "/run/php/php${php_ver}-fpm-${name}.sock" || true
            nginx_create_vhost "laravel" "$domain" "${project_root}/current/public" "unix:/run/php/php${php_ver}-fpm-${name}.sock" "" || true
            ;;
        php)
            local php_ver="${runtime_opt:-${VPSM_DEFAULT_PHP_VERSION:-8.3}}"
            validate_php_version "$php_ver" || return 1
            meta_set "$mfile" "PHP_VERSION" "$php_ver" || return 1
            php_create_pool "$name" "$php_ver" "$app_user" "/run/php/php${php_ver}-fpm-${name}.sock" || true
            nginx_create_vhost "php" "$domain" "${project_root}/current" "unix:/run/php/php${php_ver}-fpm-${name}.sock" "" || true
            ;;
        nextjs)
            local mode="${runtime_opt:-ssr}"
            meta_set "$mfile" "NEXTJS_MODE" "$mode" || return 1
            if [[ "$mode" == "static" ]]; then
                nginx_create_vhost "spa" "$domain" "${project_root}/current/out" "" "" || true
            else
                app_port="${app_port:-3000}"
                meta_set "$mfile" "APP_PORT" "$app_port" || return 1
                nginx_create_vhost "nextjs" "$domain" "" "" "$app_port" || true
            fi
            ;;
        nodejs)
            app_port="${app_port:-3001}"
            meta_set "$mfile" "APP_PORT" "$app_port" || return 1
            [[ -n "$runtime_opt" ]] && meta_set "$mfile" "START_SCRIPT" "$runtime_opt" || true
            nginx_create_vhost "nodejs" "$domain" "" "" "$app_port" || true
            ;;
        static|spa)
            local out_dir="${runtime_opt:-dist}"
            meta_set "$mfile" "OUTPUT_DIR" "$out_dir" || return 1
            nginx_create_vhost "spa" "$domain" "${project_root}/current/${out_dir}" "" "" || true
            ;;
        docker)
            app_port="${app_port:-8080}"
            meta_set "$mfile" "APP_PORT" "$app_port" || return 1
            nginx_create_vhost "reverse-proxy" "$domain" "" "" "$app_port" || true
            ;;
        *)
            log_error "Unsupported project type: ${ptype}"
            return 1
            ;;
    esac

    log_success "Project '${name}' (${ptype}) created at ${project_root}."
}

project_deploy() {
    local name="$1"
    validate_project_name "$name" || { log_error "Invalid project name: ${name}"; return 1; }
    meta_project_exists "$name" || { log_error "Project '${name}' not found."; return 1; }

    vpsm_lock_acquire "deploy-${name}" 60 || return 1
    local rc=0
    local ptype
    ptype="$(meta_get "$(meta_project_file "$name")" "TYPE")"
    case "$ptype" in
        laravel)    deploy_laravel "$name" || rc=$? ;;
        php)        deploy_php "$name" || rc=$? ;;
        nextjs)     deploy_nextjs "$name" || rc=$? ;;
        nodejs)     deploy_nodejs "$name" || rc=$? ;;
        static|spa) deploy_static "$name" || rc=$? ;;
        docker)     deploy_docker "$name" || rc=$? ;;
        *) log_error "Unknown project type '${ptype}' for '${name}'"; rc=1 ;;
    esac
    vpsm_lock_release "deploy-${name}"
    return "$rc"
}

project_history() {
    local name="$1"
    validate_project_name "$name" || { log_error "Invalid project name: ${name}"; return 1; }
    local hfile
    hfile="$(meta_history_file "$name")"
    if [[ ! -f "$hfile" ]]; then
        printf 'No deployment history for %s.\n' "$name"
        return 0
    fi
    printf '%-22s %-18s %-10s %-12s %s\n' "TIMESTAMP" "DEPLOY_ID" "STATUS" "REF" "NOTE"
    menu_divider
    tail -n 20 "$hfile" | while IFS='|' read -r ts id st ref note; do
        printf '%-22s %-18s %-10s %-12s %s\n' "$ts" "$id" "$st" "$ref" "$note"
    done
}

project_remove() {
    local name="$1"
    validate_project_name "$name" || { log_error "Invalid project name: ${name}"; return 1; }
    meta_project_exists "$name" || { log_error "Project '${name}' not found."; return 1; }

    if ! vpsm_confirm_exact "Remove project '${name}' from VPS Manager (source code and DB will be preserved by default)?" "REMOVE ${name}"; then
        return 0
    fi
    local mfile
    mfile="$(meta_project_file "$name")"
    local domain project_root
    domain="$(meta_get "$mfile" "DOMAIN")"
    project_root="$(meta_get "$mfile" "PROJECT_ROOT")"

    backup_file "$mfile" "projects" >/dev/null || true
    [[ -n "$domain" ]] && nginx_disable_site "$domain" >/dev/null 2>&1 || true
    vpsm_run rm -f "$mfile" || return 1
    log_success "Unregistered project '${name}'. Source code preserved at ${project_root}."
}

project_status() {
    local name="$1"
    validate_project_name "$name" || { log_error "Invalid project name: ${name}"; return 1; }
    meta_project_exists "$name" || { log_error "Project '${name}' not found."; return 1; }
    local mfile
    mfile="$(meta_project_file "$name")"
    menu_header "PROJECT: ${name}"
    cat "$mfile"
    local root
    root="$(meta_get "$mfile" "PROJECT_ROOT")"
    if [[ -L "${root}/current" ]]; then
        printf 'CURRENT_RELEASE=%s\n' "$(basename "$(readlink -f "${root}/current")")"
    fi
}

project_cli() {
    local action="${1:-list}"
    shift || true
    case "$action" in
        list)     project_list ;;
        status)   project_status "${1:-}" ;;
        deploy)   project_deploy "${1:-}" ;;
        rollback) deploy_rollback_release "${1:-}" "${2:-}" ;;
        history)  project_history "${1:-}" ;;
        remove)   project_remove "${1:-}" ;;
        create)   project_create "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-main}" "${6:-}" "${7:-}" ;;
        *)
            printf 'Usage: vps-manager project {list|status <name>|create <type> <name> <domain> <git_url> [ref] [opt] [port]|deploy <name>|rollback <name> [release]|history <name>|remove <name>}\n'
            return 1
            ;;
    esac
}

project_menu() {
    local choice name domain git_url git_ref opt port
    while true; do
        menu_header "PROJECT & DEPLOYMENT MANAGEMENT"
        menu_print_item "1" "List Projects"
        menu_print_item "2" "Create Laravel Project"
        menu_print_item "3" "Create PHP Project"
        menu_print_item "4" "Create Next.js Project"
        menu_print_item "5" "Create Node.js Project"
        menu_print_item "6" "Create Static / SPA Website"
        menu_print_item "7" "Create Docker Project"
        menu_print_item "8" "Deploy / Redeploy Project"
        menu_print_item "9" "Rollback Project"
        menu_print_item "10" "Project Status & Config"
        menu_print_item "11" "Deployment History"
        menu_print_item "12" "Remove Project"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) project_list; vpsm_pause ;;
            2|3|4|5|6|7)
                local ptype=""
                case "$choice" in
                    2) ptype="laravel" ;;
                    3) ptype="php" ;;
                    4) ptype="nextjs" ;;
                    5) ptype="nodejs" ;;
                    6) ptype="spa" ;;
                    7) ptype="docker" ;;
                esac
                vpsm_prompt_input "Project name" "" name
                vpsm_prompt_input "Domain" "" domain
                vpsm_prompt_input "Git URL" "" git_url
                vpsm_prompt_input "Git branch/tag" "main" git_ref
                opt=""; port=""
                case "$ptype" in
                    laravel|php) vpsm_prompt_input "PHP version" "8.3" opt ;;
                    nextjs)
                        vpsm_prompt_input "Mode (ssr|standalone|static)" "ssr" opt
                        [[ "$opt" != "static" ]] && vpsm_prompt_input "Localhost port" "3000" port
                        ;;
                    nodejs)
                        vpsm_prompt_input "Start script" "dist/index.js" opt
                        vpsm_prompt_input "Localhost port" "3001" port
                        ;;
                    spa) vpsm_prompt_input "Output directory" "dist" opt ;;
                    docker) vpsm_prompt_input "Exposed localhost port" "8080" port ;;
                esac
                project_create "$ptype" "$name" "$domain" "$git_url" "$git_ref" "$opt" "$port"
                vpsm_pause ;;
            8) vpsm_prompt_input "Project name" "" name; project_deploy "$name"; vpsm_pause ;;
            9) vpsm_prompt_input "Project name" "" name; deploy_rollback_release "$name"; vpsm_pause ;;
            10) vpsm_prompt_input "Project name" "" name; project_status "$name"; vpsm_pause ;;
            11) vpsm_prompt_input "Project name" "" name; project_history "$name"; vpsm_pause ;;
            12) vpsm_prompt_input "Project name" "" name; project_remove "$name"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
