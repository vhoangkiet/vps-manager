# shellcheck shell=bash
# modules/ssl.sh - Certbot / Let's Encrypt SSL management

[[ -n "${_VPSM_MOD_SSL_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_SSL_LOADED=1

ssl_is_installed() {
    vpsm_cmd_exists certbot
}

ssl_install() {
    vpsm_set_log_context "ssl" "install"
    pkg_install certbot python3-certbot-nginx || return 1
    log_success "Certbot installed: $(certbot --version 2>&1 || printf 'ok')"
}

ssl_upgrade() {
    vpsm_set_log_context "ssl" "upgrade"
    pkg_upgrade_packages certbot python3-certbot-nginx
}

ssl_list_certs() {
    ssl_is_installed || { log_error "Certbot is not installed."; return 1; }
    certbot certificates
}

ssl_issue() {
    local domain="$1"
    local email="$2"
    local staging="${3:-0}"
    local redirect="${4:-1}"

    vpsm_set_log_context "ssl" "issue"
    ssl_is_installed || { log_error "Certbot is not installed. Install it first."; return 1; }
    validate_domain "$domain" || { log_error "Invalid domain: ${domain}"; return 1; }
    validate_email "$email" || { log_error "Invalid email: ${email}"; return 1; }

    local resolved
    resolved="$(net_resolve_domain "$domain" || true)"
    if [[ -z "$resolved" ]]; then
        log_warn "DNS A record for '${domain}' could not be resolved right now."
        if ! vpsm_confirm "Continue issuing SSL anyway?"; then
            return 1
        fi
    else
        log_info "DNS check: ${domain} -> ${resolved}"
    fi

    local -a args=(certbot --nginx --non-interactive --agree-tos --email "$email" -d "$domain")
    [[ "$staging" == "1" ]] && args+=(--staging)
    [[ "$redirect" == "1" ]] && args+=(--redirect)

    vpsm_require_root || return 1
    vpsm_run "${args[@]}" || {
        log_error "SSL issuance failed for ${domain}."
        return 1
    }
    if nginx_is_installed; then
        nginx_test_config || log_warn "Nginx test reported issues after SSL issuance."
    fi
    log_success "SSL certificate issued for ${domain}."
}

ssl_renew_dry_run() {
    ssl_is_installed || { log_error "Certbot is not installed."; return 1; }
    vpsm_require_root || return 1
    vpsm_run certbot renew --dry-run
}

ssl_renew_now() {
    ssl_is_installed || { log_error "Certbot is not installed."; return 1; }
    vpsm_require_root || return 1
    vpsm_run certbot renew
}

ssl_delete_cert() {
    local cert_name="$1"
    ssl_is_installed || { log_error "Certbot is not installed."; return 1; }
    validate_domain "$cert_name" || { log_error "Invalid certificate name: ${cert_name}"; return 1; }
    if ! vpsm_confirm_exact "Delete SSL certificate '${cert_name}'?" "DELETE SSL ${cert_name}"; then
        return 0
    fi
    vpsm_require_root || return 1
    vpsm_run certbot delete --cert-name "$cert_name" --non-interactive
}

ssl_cli() {
    local action="${1:-list}"
    shift || true
    case "$action" in
        install)  ssl_install ;;
        upgrade)  ssl_upgrade ;;
        list)     ssl_list_certs ;;
        issue)    ssl_issue "${1:-}" "${2:-}" "${3:-0}" "${4:-1}" ;;
        renew)    ssl_renew_now ;;
        dry-run)  ssl_renew_dry_run ;;
        delete)   ssl_delete_cert "${1:-}" ;;
        *)
            printf 'Usage: vps-manager ssl {install|upgrade|list|issue <domain> <email> [staging=0|1] [redirect=0|1]|renew|dry-run|delete <domain>}\n'
            return 1
            ;;
    esac
}

ssl_menu() {
    local choice domain email staging
    while true; do
        menu_header "CERTBOT / SSL MANAGEMENT"
        printf 'Certbot: %s\n\n' "$(ssl_is_installed && menu_status_badge installed || menu_status_badge not-installed)"
        menu_print_item "1" "Install Certbot + Nginx Plugin"
        menu_print_item "2" "Upgrade Certbot"
        menu_print_item "3" "List Certificates"
        menu_print_item "4" "Issue Let's Encrypt SSL"
        menu_print_item "5" "Test Renewal (Dry Run)"
        menu_print_item "6" "Renew Certificates Now"
        menu_print_item "7" "Delete Certificate"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) ssl_install; vpsm_pause ;;
            2) ssl_upgrade; vpsm_pause ;;
            3) ssl_list_certs; vpsm_pause ;;
            4)
                vpsm_prompt_input "Domain" "" domain
                vpsm_prompt_input "Email for renewal notices" "" email
                vpsm_prompt_input "Use staging environment? (0=no, 1=yes)" "0" staging
                ssl_issue "$domain" "$email" "$staging" 1; vpsm_pause ;;
            5) ssl_renew_dry_run; vpsm_pause ;;
            6) ssl_renew_now; vpsm_pause ;;
            7) vpsm_prompt_input "Certificate name (domain)" "" domain; ssl_delete_cert "$domain"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
