# shellcheck shell=bash
# modules/postgresql.sh - PostgreSQL (PGDG APT), clusters, databases, least-privilege roles, backup/restore & tuning

[[ -n "${_VPSM_MOD_POSTGRESQL_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_POSTGRESQL_LOADED=1

pg_is_installed() {
    vpsm_cmd_exists psql
}

pg_setup_pgdg_repo() {
    vpsm_require_root || return 1
    vpsm_detect_os
    if [[ -f /etc/apt/sources.list.d/pgdg.list ]]; then
        return 0
    fi
    pkg_install curl ca-certificates gpg lsb-release || return 1
    log_info "Configuring official PostgreSQL PGDG APT repository for ${OS_VERSION_CODENAME}..."
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Configure apt.postgresql.org PGDG repo for %s\n' "$OS_VERSION_CODENAME" >&2
        return 0
    fi
    install -d /usr/share/postgresql-common/pgdg
    curl -fsSL -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc \
        https://www.postgresql.org/media/keys/ACCC4CF8.asc || {
        log_error "Failed to download PostgreSQL PGDG signing key."
        return 1
    }
    fs_atomic_write "/etc/apt/sources.list.d/pgdg.list" \
        "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt ${OS_VERSION_CODENAME}-pgdg main"$'\n' \
        0644 || return 1
    pkg_update 1
}

pg_install_version() {
    local ver="${1:-${VPSM_DEFAULT_PG_VERSION:-16}}"
    vpsm_set_log_context "postgresql" "install"
    validate_pg_version "$ver" || { log_error "Invalid PostgreSQL version: ${ver}"; return 1; }

    pg_setup_pgdg_repo || return 1
    if ! vpsm_is_dry_run && ! pkg_exists_in_apt "postgresql-${ver}"; then
        log_error "Package postgresql-${ver} is not available for this OS."
        return 1
    fi
    pkg_install "postgresql-${ver}" "postgresql-client-${ver}" || return 1
    svc_action enable postgresql || true
    svc_action start postgresql || true
    log_success "PostgreSQL ${ver} installed (listening on localhost by default)."
}

pg_list_clusters() {
    if vpsm_cmd_exists pg_lsclusters; then
        pg_lsclusters
    else
        log_warn "pg_lsclusters not available (is PostgreSQL installed?)."
        return 1
    fi
}

pg_list_databases() {
    pg_is_installed || { log_error "PostgreSQL is not installed."; return 1; }
    sec_run_as_user postgres psql -c "\l+"
}

pg_list_roles() {
    pg_is_installed || { log_error "PostgreSQL is not installed."; return 1; }
    sec_run_as_user postgres psql -c "\du"
}

pg_create_user_and_db() {
    local db_name="$1"
    local db_user="$2"
    local db_pass="${3:-}"

    vpsm_set_log_context "postgresql" "create-db"
    validate_db_name "$db_name" || { log_error "Invalid database name: ${db_name}"; return 1; }
    validate_db_name "$db_user" || { log_error "Invalid database user: ${db_user}"; return 1; }
    pg_is_installed || { log_error "PostgreSQL is not installed."; return 1; }
    vpsm_require_root || return 1

    if [[ -z "$db_pass" ]]; then
        db_pass="$(sec_generate_password 24)" || return 1
    fi

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Create least-privilege role %s and database %s\n' "$db_user" "$db_name" >&2
        return 0
    fi

    # Feed SQL via stdin to avoid leaking password in process argv / shell history
    sec_run_as_user postgres psql -v ON_ERROR_STOP=1 <<SQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '${db_user}') THEN
        CREATE ROLE "${db_user}" WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD '${db_pass//\'/\'\'}';
    END IF;
END
\$\$;
SQL
    if ! sec_run_as_user postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='${db_name}'" | grep -q 1; then
        sec_run_as_user postgres psql -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"${db_name}\" OWNER \"${db_user}\";" || return 1
    fi
    sec_run_as_user postgres psql -v ON_ERROR_STOP=1 -c "REVOKE ALL ON DATABASE \"${db_name}\" FROM PUBLIC; GRANT ALL PRIVILEGES ON DATABASE \"${db_name}\" TO \"${db_user}\";" || return 1
    log_success "Database '${db_name}' and least-privilege user '${db_user}' are ready."
}

pg_drop_database() {
    local db_name="$1"
    validate_db_name "$db_name" || { log_error "Invalid database name: ${db_name}"; return 1; }
    pg_is_installed || { log_error "PostgreSQL is not installed."; return 1; }
    vpsm_require_root || return 1

    if ! vpsm_confirm_exact "DANGER: Permanently DROP database '${db_name}' and all its data?" "DROP ${db_name}"; then
        log_info "Drop database cancelled."
        return 0
    fi
    vpsm_run sec_run_as_user postgres psql -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS \"${db_name}\";" || return 1
    log_success "Dropped database '${db_name}'."
}

pg_backup_db() {
    local db_name="$1"
    local format="${2:-custom}"
    vpsm_set_log_context "postgresql" "backup"
    validate_db_name "$db_name" || { log_error "Invalid database name: ${db_name}"; return 1; }
    pg_is_installed || { log_error "PostgreSQL is not installed."; return 1; }

    local ts ext pg_fmt
    ts="$(vpsm_timestamp)"
    case "$format" in
        plain|sql) ext="sql.gz"; pg_fmt="plain" ;;
        *)         ext="dump";   pg_fmt="custom" ;;
    esac

    local dst_dir="${VPSM_BACKUP_DIR}/postgresql"
    local dst="${dst_dir}/${db_name}_${ts}.${ext}"

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] pg_dump (%s) %s -> %s\n' "$pg_fmt" "$db_name" "$dst" >&2
        return 0
    fi

    mkdir -p "$dst_dir" || return 1
    chmod 0700 "${VPSM_BACKUP_DIR}" "$dst_dir" 2>/dev/null || true

    if [[ "$pg_fmt" == "custom" ]]; then
        sec_run_as_user postgres pg_dump -Fc "$db_name" > "$dst" || { rm -f "$dst"; log_error "pg_dump failed for ${db_name}"; return 1; }
    else
        sec_run_as_user postgres pg_dump -Fp "$db_name" | gzip -c > "$dst" || { rm -f "$dst"; log_error "pg_dump failed for ${db_name}"; return 1; }
    fi
    chmod 0600 "$dst" 2>/dev/null || true
    backup_verify_file "$dst" || return 1
    log_success "Database '${db_name}' backed up to ${dst}"
    printf '%s\n' "$dst"
}

pg_restore_db() {
    local db_name="$1"
    local backup_file="$2"
    vpsm_set_log_context "postgresql" "restore"
    validate_db_name "$db_name" || { log_error "Invalid database name: ${db_name}"; return 1; }
    [[ -f "$backup_file" ]] || { log_error "Backup file not found: ${backup_file}"; return 1; }
    pg_is_installed || { log_error "PostgreSQL is not installed."; return 1; }

    if ! vpsm_confirm_exact "Restore '${backup_file}' into '${db_name}' (may overwrite existing data)?" "RESTORE ${db_name}"; then
        return 0
    fi

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Restore %s -> %s\n' "$backup_file" "$db_name" >&2
        return 0
    fi

    case "$backup_file" in
        *.dump)
            sec_run_as_user postgres pg_restore --clean --if-exists -d "$db_name" < "$backup_file" || {
                log_error "pg_restore failed for ${db_name}."
                return 1
            }
            ;;
        *.sql.gz)
            gzip -dc "$backup_file" | sec_run_as_user postgres psql -v ON_ERROR_STOP=1 -d "$db_name" || {
                log_error "psql restore failed for ${db_name}."
                return 1
            }
            ;;
        *.sql)
            sec_run_as_user postgres psql -v ON_ERROR_STOP=1 -d "$db_name" < "$backup_file" || {
                log_error "psql restore failed for ${db_name}."
                return 1
            }
            ;;
        *)
            log_error "Unsupported backup format: ${backup_file}"
            return 1
            ;;
    esac
    log_success "Database '${db_name}' restored from ${backup_file}."
}

pg_recommend_tuning() {
    local ver="${1:-16}"
    local workload="${2:-web}"
    local total_mb cpu_cores shared_mb eff_mb work_mb maint_mb max_conn

    total_mb="$(awk '/MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || printf '2048')"
    cpu_cores="$(nproc 2>/dev/null || printf '2')"
    shared_mb=$((total_mb / 4)); [[ "$shared_mb" -lt 128 ]] && shared_mb=128
    eff_mb=$((total_mb * 3 / 4)); [[ "$eff_mb" -lt 256 ]] && eff_mb=256
    maint_mb=$((total_mb / 16)); [[ "$maint_mb" -lt 64 ]] && maint_mb=64; [[ "$maint_mb" -gt 1024 ]] && maint_mb=1024
    max_conn=100; [[ "$total_mb" -lt 1536 ]] && max_conn=50
    work_mb=$((total_mb / max_conn / 2)); [[ "$work_mb" -lt 4 ]] && work_mb=4

    printf 'Recommended PostgreSQL %s tuning (RAM=%dMB, CPU=%d, workload=%s):\n' "$ver" "$total_mb" "$cpu_cores" "$workload"
    printf '  listen_addresses = '\''localhost'\''\n'
    printf '  max_connections = %d\n' "$max_conn"
    printf '  shared_buffers = %dMB\n' "$shared_mb"
    printf '  effective_cache_size = %dMB\n' "$eff_mb"
    printf '  work_mem = %dMB\n' "$work_mb"
    printf '  maintenance_work_mem = %dMB\n' "$maint_mb"
}

pg_cli() {
    local action="${1:-databases}"
    shift || true
    case "$action" in
        install)   pg_install_version "${1:-16}" ;;
        clusters)  pg_list_clusters ;;
        databases) pg_list_databases ;;
        roles)     pg_list_roles ;;
        create-db) pg_create_user_and_db "${1:-}" "${2:-}" "${3:-}" ;;
        drop-db)   pg_drop_database "${1:-}" ;;
        backup)    pg_backup_db "${1:-}" "${2:-custom}" ;;
        restore)   pg_restore_db "${1:-}" "${2:-}" ;;
        tuning)    pg_recommend_tuning "${1:-16}" "${2:-web}" ;;
        *)
            printf 'Usage: vps-manager postgresql {install <ver>|clusters|databases|roles|create-db <db> <user> [pass]|drop-db <db>|backup <db> [custom|plain]|restore <db> <file>|tuning [ver]}\n'
            return 1
            ;;
    esac
}

pg_menu() {
    local choice ver db user bfile
    while true; do
        menu_header "POSTGRESQL MANAGEMENT"
        printf 'Service: %s\n\n' "$(menu_status_badge "$(svc_status_label postgresql)")"
        menu_print_item "1" "Install PostgreSQL (PGDG)"
        menu_print_item "2" "List Clusters"
        menu_print_item "3" "List Databases"
        menu_print_item "4" "List Roles / Users"
        menu_print_item "5" "Create Database & Least-Privilege User"
        menu_print_item "6" "Backup Database"
        menu_print_item "7" "Restore Database"
        menu_print_item "8" "Show Recommended Tuning"
        menu_print_item "9" "Drop Database (Danger)"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) vpsm_prompt_input "PostgreSQL version (14|15|16|17)" "${VPSM_DEFAULT_PG_VERSION:-16}" ver; pg_install_version "$ver"; vpsm_pause ;;
            2) pg_list_clusters; vpsm_pause ;;
            3) pg_list_databases; vpsm_pause ;;
            4) pg_list_roles; vpsm_pause ;;
            5)
                vpsm_prompt_input "Database name" "" db
                vpsm_prompt_input "Database user" "$db" user
                pg_create_user_and_db "$db" "$user" ""; vpsm_pause ;;
            6) vpsm_prompt_input "Database name" "" db; pg_backup_db "$db" "custom"; vpsm_pause ;;
            7)
                vpsm_prompt_input "Database name" "" db
                vpsm_prompt_input "Backup file path" "" bfile
                pg_restore_db "$db" "$bfile"; vpsm_pause ;;
            8) pg_recommend_tuning "${VPSM_DEFAULT_PG_VERSION:-16}" "web"; vpsm_pause ;;
            9) vpsm_prompt_input "Database name to DROP" "" db; pg_drop_database "$db"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
