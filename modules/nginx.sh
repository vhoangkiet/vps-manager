# shellcheck shell=bash
# modules/nginx.sh - Nginx installation, service control, virtual host templates & safe reload

[[ -n "${_VPSM_MOD_NGINX_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_NGINX_LOADED=1

nginx_is_installed() {
    vpsm_cmd_exists nginx
}

nginx_version() {
    if nginx_is_installed; then
        nginx -v 2>&1 | sed 's/.*nginx\///'
    else
        printf 'not-installed'
    fi
}

nginx_install() {
    vpsm_set_log_context "nginx" "install"
    if nginx_is_installed; then
        log_info "Nginx is already installed (version: $(nginx_version))."
        return 0
    fi
    pkg_install nginx || return 1
    svc_action enable nginx || true
    svc_action start nginx || true
    log_success "Nginx installed ($(nginx_version))."
}

nginx_upgrade() {
    vpsm_set_log_context "nginx" "upgrade"
    pkg_upgrade_packages nginx || return 1
    nginx_safe_reload
}

nginx_uninstall() {
    vpsm_set_log_context "nginx" "uninstall"
    vpsm_require_root || return 1
    if ! vpsm_confirm_exact "This will remove Nginx packages (sites configs will remain)." "REMOVE NGINX"; then
        log_info "Nginx uninstall cancelled."
        return 0
    fi
    svc_action stop nginx || true
    pkg_remove nginx nginx-common
}

nginx_test_config() {
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] nginx -t\n' >&2
        return 0
    fi
    if ! nginx_is_installed; then
        log_error "Nginx is not installed."
        return 1
    fi
    nginx -t
}

nginx_safe_reload() {
    vpsm_require_root || return 1
    if ! nginx_test_config; then
        log_error "Nginx config test failed! Reload aborted to prevent downtime."
        return 1
    fi
    svc_action reload nginx
}

nginx_list_sites() {
    local avail="${NGINX_SITES_AVAILABLE:-/etc/nginx/sites-available}"
    local enabled="${NGINX_SITES_ENABLED:-/etc/nginx/sites-enabled}"
    printf '%-30s %-10s %-10s\n' "SITE" "STATE" "OWNER"
    menu_divider
    if [[ ! -d "$avail" ]]; then
        printf 'No sites-available directory found (%s).\n' "$avail"
        return 0
    fi
    local f name state owner
    for f in "${avail}"/*; do
        [[ -f "$f" ]] || continue
        name="$(basename "$f")"
        [[ -L "${enabled}/${name}" || -f "${enabled}/${name}" ]] && state="enabled" || state="disabled"
        fs_is_managed_file "$f" && owner="managed" || owner="manual"
        printf '%-30s %-10s %-10s\n' "$name" "$state" "$owner"
    done
}

# Check if a server_name already exists in another vhost
nginx_domain_exists() {
    local domain="$1"
    local avail="${NGINX_SITES_AVAILABLE:-/etc/nginx/sites-available}"
    [[ -d "$avail" ]] || return 1
    grep -rnE "server_name[[:space:]].*\b${domain//./\\.}\b" "$avail" 2>/dev/null | head -n 1
}

nginx_create_vhost() {
    local template="$1"
    local domain="$2"
    local doc_root="${3:-}"
    local php_socket="${4:-}"
    local app_port="${5:-}"
    local upload_size="${6:-64M}"
    local proxy_timeout="${7:-60}"
    local include_www="${8:-0}"

    vpsm_set_log_context "nginx" "create-vhost"
    validate_domain "$domain" || { log_error "Invalid domain: ${domain}"; return 1; }
    validate_size_spec "$upload_size" || { log_error "Invalid upload size: ${upload_size}"; return 1; }
    validate_positive_int "$proxy_timeout" || { log_error "Invalid timeout: ${proxy_timeout}"; return 1; }

    local tpl_file="${VPSM_ROOT}/templates/nginx/${template}.conf"
    case "$template" in
        react|vue|vite|nextjs-static|spa)
            tpl_file="${VPSM_ROOT}/templates/nginx/spa.conf" ;;
        docker|generic-proxy|reverse-proxy)
            tpl_file="${VPSM_ROOT}/templates/nginx/reverse-proxy.conf" ;;
        nextjs-ssr|nextjs-standalone|nextjs)
            tpl_file="${VPSM_ROOT}/templates/nginx/nextjs.conf" ;;
    esac

    if [[ ! -f "$tpl_file" ]]; then
        log_error "Nginx template not found: ${template}"
        return 1
    fi

    local avail="${NGINX_SITES_AVAILABLE:-/etc/nginx/sites-available}"
    local enabled="${NGINX_SITES_ENABLED:-/etc/nginx/sites-enabled}"
    local vhost_path="${avail}/${domain}"

    if [[ -f "$vhost_path" ]] && ! fs_is_managed_file "$vhost_path"; then
        if ! vpsm_confirm "Existing vhost '${domain}' was created manually. Overwrite?"; then
            log_info "Aborted overwriting manual vhost '${domain}'."
            return 1
        fi
    fi

    local backup_path=""
    if [[ -f "$vhost_path" ]]; then
        backup_path="$(backup_file "$vhost_path" "nginx")"
    fi

    local server_names="$domain"
    [[ "$include_www" == "1" ]] && server_names="${domain} www.${domain}"

    local access_log="${NGINX_LOG_DIR:-/var/log/nginx}/${domain}.access.log"
    local error_log="${NGINX_LOG_DIR:-/var/log/nginx}/${domain}.error.log"

    if ! vpsm_is_dry_run; then
        mkdir -p "$avail" "$enabled" || return 1
    fi

    vpsm_render_template "$tpl_file" "$vhost_path" \
        "DOMAIN=${domain}" \
        "SERVER_NAMES=${server_names}" \
        "DOC_ROOT=${doc_root}" \
        "PHP_FASTCGI_PASS=${php_socket}" \
        "APP_PORT=${app_port}" \
        "UPLOAD_SIZE=${upload_size}" \
        "PROXY_TIMEOUT=${proxy_timeout}" \
        "ACCESS_LOG=${access_log}" \
        "ERROR_LOG=${error_log}" || return 1

    if [[ ! -e "${enabled}/${domain}" ]]; then
        vpsm_run ln -s "$vhost_path" "${enabled}/${domain}" || return 1
    fi

    if nginx_is_installed && ! nginx_test_config; then
        log_error "Generated Nginx config failed validation! Rolling back..."
        if [[ -n "$backup_path" && -f "$backup_path" ]]; then
            backup_restore_file "$backup_path" "$vhost_path"
        else
            vpsm_run rm -f "${enabled}/${domain}" "$vhost_path"
        fi
        return 1
    fi

    if svc_is_active nginx; then
        nginx_safe_reload || return 1
    fi
    log_success "Virtual host '${domain}' configured using template '${template}'."
}

nginx_enable_site() {
    local domain="$1"
    validate_domain "$domain" || { log_error "Invalid domain: ${domain}"; return 1; }
    local avail="${NGINX_SITES_AVAILABLE:-/etc/nginx/sites-available}"
    local enabled="${NGINX_SITES_ENABLED:-/etc/nginx/sites-enabled}"
    [[ -f "${avail}/${domain}" ]] || { log_error "Vhost not found: ${domain}"; return 1; }
    vpsm_run ln -sf "${avail}/${domain}" "${enabled}/${domain}" || return 1
    nginx_safe_reload
}

nginx_disable_site() {
    local domain="$1"
    validate_domain "$domain" || { log_error "Invalid domain: ${domain}"; return 1; }
    local enabled="${NGINX_SITES_ENABLED:-/etc/nginx/sites-enabled}"
    vpsm_run rm -f "${enabled}/${domain}" || return 1
    nginx_safe_reload
}

nginx_remove_site() {
    local domain="$1"
    validate_domain "$domain" || { log_error "Invalid domain: ${domain}"; return 1; }
    local avail="${NGINX_SITES_AVAILABLE:-/etc/nginx/sites-available}"
    local enabled="${NGINX_SITES_ENABLED:-/etc/nginx/sites-enabled}"
    [[ -f "${avail}/${domain}" ]] || { log_error "Vhost not found: ${domain}"; return 1; }
    if ! vpsm_confirm "Delete Nginx virtual host '${domain}' (a backup will be saved)?"; then
        return 0
    fi
    backup_file "${avail}/${domain}" "nginx" >/dev/null || true
    vpsm_run rm -f "${enabled}/${domain}" "${avail}/${domain}" || return 1
    if svc_is_active nginx; then
        nginx_safe_reload
    fi
    log_success "Removed virtual host '${domain}'."
}

nginx_cli() {
    local action="${1:-status}"
    shift || true
    case "$action" in
        install) nginx_install ;;
        upgrade) nginx_upgrade ;;
        status)  svc_show_status nginx ;;
        start|stop|restart|enable|disable) svc_action "$action" nginx ;;
        reload)  nginx_safe_reload ;;
        test)    nginx_test_config ;;
        list)    nginx_list_sites ;;
        enable-site)  nginx_enable_site "${1:-}" ;;
        disable-site) nginx_disable_site "${1:-}" ;;
        remove-site)  nginx_remove_site "${1:-}" ;;
        *)
            printf 'Usage: vps-manager nginx {install|upgrade|status|start|stop|restart|reload|test|list|enable-site|disable-site|remove-site}\n'
            return 1
            ;;
    esac
}

nginx_menu() {
    local choice domain template doc_root app_port php_ver
    while true; do
        menu_header "NGINX MANAGEMENT"
        printf 'Status: %s | Version: %s\n\n' "$(menu_status_badge "$(svc_status_label nginx)")" "$(nginx_version)"
        menu_print_item "1" "Install Nginx"
        menu_print_item "2" "Upgrade Nginx"
        menu_print_item "3" "List Virtual Hosts"
        menu_print_item "4" "Create Virtual Host"
        menu_print_item "5" "Enable Site"
        menu_print_item "6" "Disable Site"
        menu_print_item "7" "Remove Virtual Host"
        menu_print_item "8" "Test Config (nginx -t)"
        menu_print_item "9" "Reload Nginx (safe)"
        menu_print_item "10" "Restart Nginx"
        menu_print_item "11" "Start / Stop Nginx"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) nginx_install; vpsm_pause ;;
            2) nginx_upgrade; vpsm_pause ;;
            3) nginx_list_sites; vpsm_pause ;;
            4)
                vpsm_prompt_input "Domain" "" domain
                vpsm_prompt_input "Template (laravel|php|nextjs|nodejs|spa|static|reverse-proxy)" "static" template
                doc_root=""; app_port=""; php_ver=""
                case "$template" in
                    laravel|php)
                        vpsm_prompt_input "Document root" "/var/www/${domain}/public" doc_root
                        vpsm_prompt_input "PHP version" "${VPSM_DEFAULT_PHP_VERSION:-8.3}" php_ver
                        nginx_create_vhost "$template" "$domain" "$doc_root" "unix:/run/php/php${php_ver}-fpm.sock" ""
                        ;;
                    nextjs|nodejs|reverse-proxy)
                        vpsm_prompt_input "Backend localhost port" "3000" app_port
                        nginx_create_vhost "$template" "$domain" "" "" "$app_port"
                        ;;
                    *)
                        vpsm_prompt_input "Document root" "/var/www/${domain}" doc_root
                        nginx_create_vhost "$template" "$domain" "$doc_root" "" ""
                        ;;
                esac
                vpsm_pause ;;
            5) vpsm_prompt_input "Domain" "" domain; nginx_enable_site "$domain"; vpsm_pause ;;
            6) vpsm_prompt_input "Domain" "" domain; nginx_disable_site "$domain"; vpsm_pause ;;
            7) vpsm_prompt_input "Domain" "" domain; nginx_remove_site "$domain"; vpsm_pause ;;
            8) nginx_test_config; vpsm_pause ;;
            9) nginx_safe_reload; vpsm_pause ;;
            10) svc_action restart nginx; vpsm_pause ;;
            11)
                local act
                vpsm_prompt_input "Action (start|stop)" "start" act
                svc_action "$act" nginx
                vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
