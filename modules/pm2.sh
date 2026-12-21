# shellcheck shell=bash
# modules/pm2.sh - PM2 process manager wrapper (per application user)

[[ -n "${_VPSM_MOD_PM2_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_PM2_LOADED=1

pm2_is_installed() {
    vpsm_cmd_exists pm2
}

pm2_install() {
    vpsm_set_log_context "pm2" "install"
    node_is_installed || { log_error "Node.js must be installed before PM2."; return 1; }
    vpsm_require_root || return 1
    vpsm_run npm install -g pm2 || return 1
    log_success "PM2 installed ($(pm2 -v 2>/dev/null || printf 'ok'))."
}

pm2_upgrade() {
    vpsm_require_root || return 1
    pm2_is_installed || { log_error "PM2 is not installed."; return 1; }
    vpsm_run npm install -g pm2@latest || return 1
    log_success "PM2 updated."
}

pm2_as_user() {
    local user="$1"
    shift
    sec_run_as_user "$user" pm2 "$@"
}

pm2_list() {
    local user="${1:-}"
    if [[ -n "$user" ]]; then
        pm2_as_user "$user" list
    else
        pm2 list
    fi
}

pm2_setup_startup() {
    local user="$1"
    validate_username "$user" || { log_error "Invalid user: ${user}"; return 1; }
    vpsm_require_root || return 1
    pm2_is_installed || { log_error "PM2 is not installed."; return 1; }
    local home_dir
    home_dir="$(getent passwd "$user" | cut -d: -f6)"
    [[ -n "$home_dir" ]] || { log_error "User '${user}' not found."; return 1; }
    vpsm_run pm2 startup systemd -u "$user" --hp "$home_dir" || return 1
    pm2_as_user "$user" save || true
    log_success "Configured PM2 systemd startup for user '${user}'."
}

pm2_menu() {
    local choice user app
    while true; do
        menu_header "NODE.JS / PM2 MANAGEMENT"
        printf 'Node.js: %s | PM2: %s\n\n' "$(node_version)" "$(pm2 -v 2>/dev/null || printf 'not-installed')"
        menu_print_item "1" "Show Node / npm / pnpm / Yarn / PM2"
        menu_print_item "2" "Install / Switch Node.js LTS (NodeSource)"
        menu_print_item "3" "Install pnpm"
        menu_print_item "4" "Install Yarn"
        menu_print_item "5" "Install PM2"
        menu_print_item "6" "Update PM2"
        menu_print_item "7" "List PM2 Processes (by user)"
        menu_print_item "8" "Restart / Reload PM2 App"
        menu_print_item "9" "View PM2 App Logs"
        menu_print_item "10" "Configure PM2 Startup (by user)"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) node_cli status; vpsm_pause ;;
            2) local maj; vpsm_prompt_input "Node.js major (18|20|22|24)" "22" maj; node_install_major "$maj"; vpsm_pause ;;
            3) node_install_pnpm; vpsm_pause ;;
            4) node_install_yarn; vpsm_pause ;;
            5) pm2_install; vpsm_pause ;;
            6) pm2_upgrade; vpsm_pause ;;
            7) vpsm_prompt_input "Linux user" "" user; pm2_list "$user"; vpsm_pause ;;
            8)
                vpsm_prompt_input "Linux user" "" user
                vpsm_prompt_input "PM2 app name" "" app
                pm2_as_user "$user" reload "$app"; vpsm_pause ;;
            9)
                vpsm_prompt_input "Linux user" "" user
                vpsm_prompt_input "PM2 app name" "" app
                pm2_as_user "$user" logs "$app" --lines 50 --nostream; vpsm_pause ;;
            10) vpsm_prompt_input "Linux user" "" user; pm2_setup_startup "$user"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
