# shellcheck shell=bash
# modules/supervisor.sh - Supervisor background worker management

[[ -n "${_VPSM_MOD_SUPERVISOR_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_SUPERVISOR_LOADED=1

sup_is_installed() {
    vpsm_cmd_exists supervisorctl
}

sup_install() {
    vpsm_set_log_context "supervisor" "install"
    pkg_install supervisor || return 1
    svc_action enable supervisor || true
    svc_action start supervisor || true
    log_success "Supervisor installed."
}

sup_status() {
    sup_is_installed || { log_error "Supervisor is not installed."; return 1; }
    supervisorctl status || true
}

sup_reread_update() {
    vpsm_require_root || return 1
    sup_is_installed || { log_error "Supervisor is not installed."; return 1; }
    vpsm_run supervisorctl reread || return 1
    vpsm_run supervisorctl update || return 1
    log_success "Supervisor configuration reloaded."
}

sup_create_laravel_worker() {
    local project="$1"
    local work_dir="$2"
    local app_user="$3"
    local php_bin="${4:-/usr/bin/php}"
    local numprocs="${5:-1}"
    local queue="${6:-default}"

    vpsm_set_log_context "supervisor" "create-laravel-worker"
    validate_project_name "$project" || { log_error "Invalid project name: ${project}"; return 1; }
    validate_username "$app_user" || { log_error "Invalid user: ${app_user}"; return 1; }
    validate_safe_path "$work_dir" || { log_error "Invalid working dir: ${work_dir}"; return 1; }
    validate_positive_int "$numprocs" || { log_error "Invalid numprocs: ${numprocs}"; return 1; }

    local conf_dir="${SUPERVISOR_CONF_DIR:-/etc/supervisor/conf.d}"
    local conf_file="${conf_dir}/${project}-worker.conf"
    [[ -f "$conf_file" ]] && backup_file "$conf_file" "supervisor" >/dev/null || true

    if ! vpsm_is_dry_run; then
        mkdir -p "$conf_dir" "${VPSM_LOG_DIR}/supervisor" || return 1
    fi

    vpsm_render_template "${VPSM_ROOT}/templates/supervisor/laravel-worker.conf" "$conf_file" \
        "PROGRAM_NAME=${project}-worker" \
        "COMMAND=${php_bin} ${work_dir}/artisan queue:work --queue=${queue} --sleep=3 --tries=3 --max-time=3600" \
        "WORKING_DIR=${work_dir}" \
        "USER=${app_user}" \
        "START_RETRIES=3" \
        "NUMPROCS=${numprocs}" \
        "STDOUT_LOG=${VPSM_LOG_DIR}/supervisor/${project}-worker.out.log" \
        "STDERR_LOG=${VPSM_LOG_DIR}/supervisor/${project}-worker.err.log" \
        "LOG_MAXBYTES=10MB" \
        "LOG_BACKUPS=5" \
        "STOP_WAIT_SECS=3600" \
        "ENVIRONMENT=APP_ENV=\"production\"" || return 1

    if sup_is_installed; then
        sup_reread_update || return 1
    fi
    log_success "Created Supervisor Laravel worker '${project}-worker'."
}

sup_remove_program() {
    local name="$1"
    validate_project_name "$name" || { log_error "Invalid program name: ${name}"; return 1; }
    local conf_file="${SUPERVISOR_CONF_DIR:-/etc/supervisor/conf.d}/${name}.conf"
    [[ -f "$conf_file" ]] || { log_error "Supervisor config not found: ${conf_file}"; return 1; }
    if ! vpsm_confirm "Remove Supervisor program '${name}'?"; then
        return 0
    fi
    backup_file "$conf_file" "supervisor" >/dev/null || true
    vpsm_run supervisorctl stop "${name}:*" || true
    vpsm_run rm -f "$conf_file" || return 1
    sup_reread_update
}

sup_menu() {
    local choice project work_dir user name
    while true; do
        menu_header "SUPERVISOR MANAGEMENT"
        printf 'Service: %s\n\n' "$(menu_status_badge "$(svc_status_label supervisor)")"
        menu_print_item "1" "Install Supervisor"
        menu_print_item "2" "List Programs & Status"
        menu_print_item "3" "Create Laravel Queue Worker"
        menu_print_item "4" "Reread & Update Config"
        menu_print_item "5" "Restart Program"
        menu_print_item "6" "Remove Program"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) sup_install; vpsm_pause ;;
            2) sup_status; vpsm_pause ;;
            3)
                vpsm_prompt_input "Project name" "" project
                vpsm_prompt_input "Working directory" "/var/www/${project}/current" work_dir
                vpsm_prompt_input "Linux user" "$project" user
                sup_create_laravel_worker "$project" "$work_dir" "$user"; vpsm_pause ;;
            4) sup_reread_update; vpsm_pause ;;
            5) vpsm_prompt_input "Program name" "" name; vpsm_run supervisorctl restart "$name"; vpsm_pause ;;
            6) vpsm_prompt_input "Program config name" "" name; sup_remove_program "$name"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
