# shellcheck shell=bash
# modules/php.sh - Multi-version PHP, Sury/Ondrej APT repo, extensions, FPM pools & tuning

[[ -n "${_VPSM_MOD_PHP_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_PHP_LOADED=1

php_list_installed_versions() {
    local bin
    for bin in /usr/bin/php[78].*; do
        [[ -x "$bin" ]] || continue
        local ver
        ver="$(basename "$bin" | sed 's/^php//')"
        if validate_php_version "$ver"; then
            printf '%s\n' "$ver"
        fi
    done | sort -V
}

php_setup_sury_repo() {
    vpsm_require_root || return 1
    vpsm_detect_os
    if [[ -f /etc/apt/sources.list.d/sury-php.list ]]; then
        return 0
    fi
    pkg_install lsb-release ca-certificates curl apt-transport-https gnupg || return 1
    local keyring_deb="/tmp/debsuryorg-archive-keyring.deb"
    log_info "Configuring official packages.sury.org/php APT repository for ${OS_VERSION_CODENAME}..."
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Configure packages.sury.org/php repo for %s\n' "$OS_VERSION_CODENAME" >&2
        return 0
    fi
    curl -sSLo "$keyring_deb" "https://packages.sury.org/debsuryorg-archive-keyring.deb" || {
        log_error "Failed to download Sury archive keyring."
        return 1
    }
    dpkg -i "$keyring_deb" || { rm -f "$keyring_deb"; return 1; }
    rm -f "$keyring_deb"

    fs_atomic_write "/etc/apt/sources.list.d/sury-php.list" \
        "deb [signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg] https://packages.sury.org/php/ ${OS_VERSION_CODENAME} main"$'\n' \
        0644 || return 1
    pkg_update 1
}

php_install_version() {
    local ver="${1:-}"
    vpsm_set_log_context "php" "install"
    validate_php_version "$ver" || { log_error "Invalid PHP version: ${ver}"; return 1; }

    php_setup_sury_repo || return 1
    if ! vpsm_is_dry_run && ! pkg_exists_in_apt "php${ver}-fpm"; then
        log_error "Package php${ver}-fpm is not available in configured APT repositories."
        return 1
    fi

    local -a pkgs=(
        "php${ver}"
        "php${ver}-cli"
        "php${ver}-fpm"
        "php${ver}-common"
        "php${ver}-curl"
        "php${ver}-mbstring"
        "php${ver}-xml"
        "php${ver}-zip"
        "php${ver}-bcmath"
        "php${ver}-intl"
        "php${ver}-gd"
        "php${ver}-opcache"
        "php${ver}-pgsql"
    )
    pkg_install "${pkgs[@]}" || return 1
    svc_action enable "php${ver}-fpm" || true
    svc_action start "php${ver}-fpm" || true
    log_success "PHP ${ver} (CLI + FPM + common Laravel/PostgreSQL extensions) installed."
}

php_install_extension() {
    local ver="$1"
    local ext="$2"
    validate_php_version "$ver" || { log_error "Invalid PHP version: ${ver}"; return 1; }
    [[ "$ext" =~ ^[a-z0-9_-]+$ ]] || { log_error "Invalid extension name: ${ext}"; return 1; }
    local pkg="php${ver}-${ext}"
    if ! vpsm_is_dry_run && ! pkg_exists_in_apt "$pkg"; then
        log_error "Extension package '${pkg}' does not exist in APT."
        return 1
    fi
    pkg_install "$pkg" || return 1
    if svc_is_active "php${ver}-fpm"; then
        svc_action reload "php${ver}-fpm" || true
    fi
}

php_set_default_cli() {
    local ver="$1"
    validate_php_version "$ver" || { log_error "Invalid PHP version: ${ver}"; return 1; }
    [[ -x "/usr/bin/php${ver}" ]] || { log_error "PHP ${ver} CLI is not installed."; return 1; }
    vpsm_require_root || return 1
    vpsm_run update-alternatives --set php "/usr/bin/php${ver}" || return 1
    log_success "Default PHP CLI set to ${ver}."
}

php_uninstall_version() {
    local ver="$1"
    validate_php_version "$ver" || { log_error "Invalid PHP version: ${ver}"; return 1; }
    local users
    users="$(meta_find_projects_by_kv "PHP_VERSION" "$ver")"
    if [[ -n "$users" ]]; then
        log_error "Cannot uninstall PHP ${ver}: currently used by project(s): ${users//$'\n'/, }"
        return 1
    fi
    if ! vpsm_confirm_exact "Remove PHP ${ver} packages?" "REMOVE PHP ${ver}"; then
        return 0
    fi
    svc_action stop "php${ver}-fpm" || true
    pkg_remove "php${ver}*"
}

# Calculate recommended pm.max_children based on available RAM budget and worker size
# Output: prints formula, assumptions, and integer result on the last line
php_calc_max_children() {
    local reserve_mb="${1:-512}"
    local worker_mb="${2:-64}"
    local total_mb
    total_mb="$(awk '/MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || printf '1024')"
    local budget_mb=$((total_mb - reserve_mb))
    [[ "$budget_mb" -lt 128 ]] && budget_mb=128
    local max_children=$((budget_mb / worker_mb))
    [[ "$max_children" -lt 2 ]] && max_children=2
    printf 'Formula: (TotalRAM_MB=%d - Reserve_MB=%d) / AvgWorker_MB=%d = %d\n' \
        "$total_mb" "$reserve_mb" "$worker_mb" "$max_children" >&2
    printf '%d\n' "$max_children"
}

php_create_pool() {
    local project="$1"
    local ver="$2"
    local app_user="$3"
    local listen="${4:-/run/php/php${ver}-fpm-${project}.sock}"
    local pm_mode="${5:-dynamic}"
    local max_children="${6:-}"
    local mem_limit="${7:-256M}"

    vpsm_set_log_context "php" "create-pool"
    validate_project_name "$project" || { log_error "Invalid project name: ${project}"; return 1; }
    validate_php_version "$ver" || { log_error "Invalid PHP version: ${ver}"; return 1; }
    validate_username "$app_user" || { log_error "Invalid user: ${app_user}"; return 1; }

    case "$pm_mode" in
        static|dynamic|ondemand) ;;
        *) log_error "Invalid pm mode: ${pm_mode}"; return 1 ;;
    esac

    if [[ -z "$max_children" ]]; then
        max_children="$(php_calc_max_children 512 64)"
    fi
    local start_servers=$((max_children / 4)); [[ "$start_servers" -lt 1 ]] && start_servers=1
    local min_spare=$((start_servers))
    local max_spare=$((max_children / 2)); [[ "$max_spare" -lt "$start_servers" ]] && max_spare="$start_servers"

    local pool_dir="/etc/php/${ver}/fpm/pool.d"
    local pool_file="${pool_dir}/${project}.conf"
    local backup_path=""
    [[ -f "$pool_file" ]] && backup_path="$(backup_file "$pool_file" "php")"

    if ! vpsm_is_dry_run; then
        mkdir -p "$pool_dir" "${VPSM_LOG_DIR}/php" || return 1
    fi

    vpsm_render_template "${VPSM_ROOT}/templates/php/pool.conf" "$pool_file" \
        "PROJECT_NAME=${project}" \
        "PHP_VERSION=${ver}" \
        "POOL_NAME=${project}" \
        "APP_USER=${app_user}" \
        "APP_GROUP=${app_user}" \
        "LISTEN=${listen}" \
        "PM_MODE=${pm_mode}" \
        "PM_MAX_CHILDREN=${max_children}" \
        "PM_START_SERVERS=${start_servers}" \
        "PM_MIN_SPARE_SERVERS=${min_spare}" \
        "PM_MAX_SPARE_SERVERS=${max_spare}" \
        "PM_MAX_REQUESTS=500" \
        "PM_PROCESS_IDLE_TIMEOUT=15s" \
        "REQUEST_TERMINATE_TIMEOUT=60s" \
        "SLOWLOG_PATH=${VPSM_LOG_DIR}/php/${project}.slow.log" \
        "MEMORY_LIMIT=${mem_limit}" \
        "UPLOAD_MAX_FILESIZE=64M" \
        "POST_MAX_SIZE=64M" \
        "MAX_EXECUTION_TIME=60" \
        "MAX_INPUT_TIME=60" \
        "MAX_INPUT_VARS=3000" \
        "ERROR_LOG_PATH=${VPSM_LOG_DIR}/php/${project}.error.log" \
        "OPCACHE_MEMORY=128" || return 1

    if vpsm_cmd_exists "php-fpm${ver}" && ! vpsm_is_dry_run; then
        if ! "php-fpm${ver}" -t >/dev/null 2>&1; then
            log_error "PHP-FPM ${ver} pool config test failed! Rolling back..."
            if [[ -n "$backup_path" && -f "$backup_path" ]]; then
                backup_restore_file "$backup_path" "$pool_file"
            else
                rm -f "$pool_file"
            fi
            return 1
        fi
    fi

    if svc_is_active "php${ver}-fpm"; then
        svc_action reload "php${ver}-fpm" || return 1
    fi
    log_success "Created PHP-FPM ${ver} pool '${project}' (pm=${pm_mode}, max_children=${max_children})."
}

php_cli() {
    local action="${1:-list}"
    shift || true
    case "$action" in
        list)
            local v
            while IFS= read -r v; do
                [[ -n "$v" ]] || continue
                printf 'PHP %-6s FPM=%s\n' "$v" "$(svc_status_label "php${v}-fpm")"
            done < <(php_list_installed_versions)
            ;;
        install)     php_install_version "${1:-}" ;;
        uninstall)   php_uninstall_version "${1:-}" ;;
        default)     php_set_default_cli "${1:-}" ;;
        ext-install) php_install_extension "${1:-}" "${2:-}" ;;
        calc-fpm)    php_calc_max_children "${1:-512}" "${2:-64}" ;;
        *)
            printf 'Usage: vps-manager php {list|install <ver>|uninstall <ver>|default <ver>|ext-install <ver> <ext>|calc-fpm [reserve_mb] [worker_mb]}\n'
            return 1
            ;;
    esac
}

php_menu() {
    local choice ver ext project user
    while true; do
        menu_header "PHP & PHP-FPM MANAGEMENT"
        printf 'Installed PHP: %s\n\n' "$(php_list_installed_versions | tr '\n' ' ' || printf 'none')"
        menu_print_item "1" "List Installed PHP Versions"
        menu_print_item "2" "Install PHP Version"
        menu_print_item "3" "Install PHP Extension"
        menu_print_item "4" "Set Default PHP CLI Version"
        menu_print_item "5" "Create PHP-FPM Pool"
        menu_print_item "6" "Calculate Recommended pm.max_children"
        menu_print_item "7" "Restart PHP-FPM Service"
        menu_print_item "8" "Uninstall PHP Version"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) php_cli list; vpsm_pause ;;
            2) vpsm_prompt_input "PHP version (e.g. 8.2, 8.3, 8.4)" "8.3" ver; php_install_version "$ver"; vpsm_pause ;;
            3)
                vpsm_prompt_input "PHP version" "8.3" ver
                vpsm_prompt_input "Extension (e.g. redis, imagick, mysql, sqlite3)" "" ext
                php_install_extension "$ver" "$ext"; vpsm_pause ;;
            4) vpsm_prompt_input "PHP version" "8.3" ver; php_set_default_cli "$ver"; vpsm_pause ;;
            5)
                vpsm_prompt_input "Project name" "" project
                vpsm_prompt_input "PHP version" "8.3" ver
                vpsm_prompt_input "App user" "$project" user
                php_create_pool "$project" "$ver" "$user"; vpsm_pause ;;
            6) php_calc_max_children 512 64; vpsm_pause ;;
            7) vpsm_prompt_input "PHP version" "8.3" ver; svc_action restart "php${ver}-fpm"; vpsm_pause ;;
            8) vpsm_prompt_input "PHP version to remove" "" ver; php_uninstall_version "$ver"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
