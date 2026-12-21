# shellcheck shell=bash
# modules/backup.sh - Centralized backup & restore orchestration

[[ -n "${_VPSM_MOD_BACKUP_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_BACKUP_LOADED=1

backup_all_configs() {
    vpsm_set_log_context "backup" "configs"
    local ts
    ts="$(vpsm_timestamp)"
    local -a targets=(
        "/etc/nginx"
        "/etc/php"
        "/etc/supervisor/conf.d"
        "/etc/cron.d"
        "${VPSM_DATA_DIR}"
    )
    local t name
    for t in "${targets[@]}"; do
        [[ -d "$t" ]] || continue
        name="$(printf '%s' "$t" | tr '/' '_' | sed 's/^_//')"
        backup_directory_tar "$t" "${name}_${ts}" "configs" >/dev/null || log_warn "Skipped or failed backup for ${t}"
    done
    log_success "Configuration backup completed in ${VPSM_BACKUP_DIR}/configs."
}

backup_list() {
    if [[ ! -d "${VPSM_BACKUP_DIR}" ]]; then
        printf 'No backups directory found (%s).\n' "${VPSM_BACKUP_DIR}"
        return 0
    fi
    find "${VPSM_BACKUP_DIR}" -maxdepth 2 -type f -printf '%TY-%Tm-%Td %TH:%TM  %10s  %p\n' 2>/dev/null \
        | sort -r || find "${VPSM_BACKUP_DIR}" -maxdepth 2 -type f | sort -r
}

backup_menu() {
    local choice db
    while true; do
        menu_header "BACKUP & RESTORE"
        printf 'Backup directory: %s | Retention: %s days\n\n' "${VPSM_BACKUP_DIR}" "${VPSM_BACKUP_RETENTION_DAYS:-14}"
        menu_print_item "1" "Backup All Service Configs & Metadata"
        menu_print_item "2" "Backup PostgreSQL Database"
        menu_print_item "3" "List Available Backups"
        menu_print_item "4" "Prune Backups Older Than Retention"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) backup_all_configs; vpsm_pause ;;
            2) vpsm_prompt_input "Database name" "" db; pg_backup_db "$db" "custom"; vpsm_pause ;;
            3) backup_list; vpsm_pause ;;
            4)
                if vpsm_confirm "Prune backups older than ${VPSM_BACKUP_RETENTION_DAYS:-14} days?"; then
                    backup_prune_old "configs"
                    backup_prune_old "postgresql"
                    backup_prune_old "nginx"
                    backup_prune_old "php"
                fi
                vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
