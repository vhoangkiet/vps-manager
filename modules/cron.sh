# shellcheck shell=bash
# modules/cron.sh - Safe Cron job management (never overwrites unrelated user crontabs)

[[ -n "${_VPSM_MOD_CRON_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_CRON_LOADED=1

cron_is_installed() {
    vpsm_cmd_exists crontab
}

cron_install() {
    vpsm_set_log_context "cron" "install"
    pkg_install cron || return 1
    svc_action enable cron || true
    svc_action start cron || true
    log_success "Cron installed."
}

cron_list_system() {
    local dir="${CRON_D_DIR:-/etc/cron.d}"
    printf 'Timezone: %s\n' "$(date +%Z 2>/dev/null || printf 'unknown')"
    menu_divider
    if [[ -d "$dir" ]]; then
        local f
        for f in "${dir}"/*; do
            [[ -f "$f" ]] || continue
            printf '--- %s ---\n' "$(basename "$f")"
            cat "$f"
        done
    else
        printf 'No %s directory found.\n' "$dir"
    fi
}

cron_list_user() {
    local user="${1:-root}"
    validate_username "$user" || [[ "$user" == "root" ]] || { log_error "Invalid username: ${user}"; return 1; }
    crontab -u "$user" -l 2>/dev/null || printf 'No crontab for %s.\n' "$user"
}

cron_add_managed_job() {
    local job_name="$1"
    local expr="$2"
    local user="$3"
    local command="$4"

    vpsm_set_log_context "cron" "add"
    validate_project_name "$job_name" || { log_error "Invalid job name: ${job_name}"; return 1; }
    validate_cron_expression "$expr" || { log_error "Invalid cron expression: ${expr}"; return 1; }
    if [[ "$user" != "root" ]]; then
        validate_username "$user" || { log_error "Invalid username: ${user}"; return 1; }
    fi

    # Debian/Ubuntu cron ignores files in /etc/cron.d containing dots
    local safe_job_name="${job_name//[^a-zA-Z0-9_-]/_}"
    local cron_file="${CRON_D_DIR:-/etc/cron.d}/vpsm-${safe_job_name}"
    local content
    content="# Managed by VPS Manager CLI
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
${expr} ${user} ${command}
"
    [[ -f "$cron_file" ]] && backup_file "$cron_file" "cron" >/dev/null || true
    fs_atomic_write "$cron_file" "$content" 0644 || return 1
    log_success "Installed managed cron job '${job_name}' -> ${cron_file}"
}

cron_create_laravel_scheduler() {
    local project="$1"
    local work_dir="$2"
    local app_user="$3"
    local php_bin="${4:-/usr/bin/php}"

    validate_project_name "$project" || { log_error "Invalid project name: ${project}"; return 1; }
    validate_username "$app_user" || { log_error "Invalid user: ${app_user}"; return 1; }
    validate_safe_path "$work_dir" || { log_error "Invalid working dir: ${work_dir}"; return 1; }

    local safe_project="${project//[^a-zA-Z0-9_-]/_}"
    local cron_file="${CRON_D_DIR:-/etc/cron.d}/vpsm-${safe_project}-scheduler"
    [[ -f "$cron_file" ]] && backup_file "$cron_file" "cron" >/dev/null || true
    vpsm_render_template "${VPSM_ROOT}/templates/cron/laravel-scheduler.cron" "$cron_file" \
        "PROJECT_NAME=${project}" \
        "APP_USER=${app_user}" \
        "WORKING_DIR=${work_dir}" \
        "PHP_BIN=${php_bin}" \
        "LOG_FILE=${VPSM_LOG_DIR}/${project}-scheduler.log" || return 1
    vpsm_run chmod 0644 "$cron_file" || true
    log_success "Configured Laravel scheduler cron for '${project}'."
}

cron_remove_managed_job() {
    local job_name="$1"
    validate_project_name "$job_name" || { log_error "Invalid job name: ${job_name}"; return 1; }
    # Debian/Ubuntu cron ignores files in /etc/cron.d containing dots
    local safe_job_name="${job_name//[^a-zA-Z0-9_-]/_}"
    local cron_file="${CRON_D_DIR:-/etc/cron.d}/vpsm-${safe_job_name}"
    [[ -f "$cron_file" ]] || { log_error "Managed cron job not found: ${job_name}"; return 1; }
    if ! vpsm_confirm "Remove managed cron job '${job_name}'?"; then
        return 0
    fi
    backup_file "$cron_file" "cron" >/dev/null || true
    vpsm_run rm -f "$cron_file"
    log_success "Removed cron job '${job_name}'."
}

cron_menu() {
    local choice name expr user cmd project work_dir
    while true; do
        menu_header "CRON JOB MANAGEMENT"
        printf 'Service: %s | Timezone: %s\n\n' "$(menu_status_badge "$(svc_status_label cron)")" "$(date +%Z 2>/dev/null || printf 'unknown')"
        menu_print_item "1" "Install Cron"
        menu_print_item "2" "List System Cron Jobs (/etc/cron.d)"
        menu_print_item "3" "List User Crontab"
        menu_print_item "4" "Add Managed Cron Job"
        menu_print_item "5" "Add Laravel Scheduler Cron"
        menu_print_item "6" "Remove Managed Cron Job"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) cron_install; vpsm_pause ;;
            2) cron_list_system; vpsm_pause ;;
            3) vpsm_prompt_input "User" "root" user; cron_list_user "$user"; vpsm_pause ;;
            4)
                vpsm_prompt_input "Job name" "" name
                vpsm_prompt_input "Cron expression (e.g. 0 2 * * *)" "0 2 * * *" expr
                vpsm_prompt_input "User" "root" user
                vpsm_prompt_input "Command" "" cmd
                cron_add_managed_job "$name" "$expr" "$user" "$cmd"; vpsm_pause ;;
            5)
                vpsm_prompt_input "Project name" "" project
                vpsm_prompt_input "Working dir" "/var/www/${project}/current" work_dir
                vpsm_prompt_input "App user" "$project" user
                cron_create_laravel_scheduler "$project" "$work_dir" "$user"; vpsm_pause ;;
            6) vpsm_prompt_input "Job name" "" name; cron_remove_managed_job "$name"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
