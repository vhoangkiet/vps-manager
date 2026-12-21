# shellcheck shell=bash
# modules/system.sh - System information, packages, swap, timezone, logs, reboot check

[[ -n "${_VPSM_MOD_SYSTEM_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_SYSTEM_LOADED=1

sys_summary_line() {
    vpsm_detect_os
    local host cpu_cores mem_info disk_info up_info
    host="$(hostname 2>/dev/null || printf 'unknown')"
    cpu_cores="$(nproc 2>/dev/null || printf '?')"
    if vpsm_cmd_exists free; then
        mem_info="$(free -h 2>/dev/null | awk '/^Mem:/ {print $3 " / " $2}')"
    else
        mem_info="unknown"
    fi
    disk_info="$(df -h / 2>/dev/null | awk 'NR==2 {print $3 " / " $2 " (" $5 ")"}')"
    up_info="$(uptime -p 2>/dev/null || uptime 2>/dev/null | sed 's/^.*up /up /' | cut -d, -f1 || printf 'unknown')"

    printf 'Hostname : %s\n' "$host"
    printf 'OS       : %s (%s)\n' "$OS_PRETTY_NAME" "$OS_ARCH"
    printf 'CPU      : %s core(s)\n' "$cpu_cores"
    printf 'RAM      : %s\n' "${mem_info:-unknown}"
    printf 'Disk     : %s\n' "${disk_info:-unknown}"
    printf 'Uptime   : %s\n' "${up_info:-unknown}"
}

sys_status() {
    vpsm_set_log_context "system" "status"
    vpsm_detect_os
    menu_header "SYSTEM INFORMATION"
    sys_summary_line
    printf 'Kernel   : %s\n' "$(uname -r 2>/dev/null || printf 'unknown')"
    printf 'IP Addr  : %s\n' "$(net_get_public_ip)"
    if vpsm_cmd_exists timedatectl; then
        printf 'Timezone : %s\n' "$(timedatectl show -p Timezone --value 2>/dev/null || printf 'unknown')"
    elif [[ -f /etc/timezone ]]; then
        printf 'Timezone : %s\n' "$(cat /etc/timezone)"
    fi
    if vpsm_cmd_exists free; then
        printf '\nSwap Usage:\n'
        free -h | awk 'NR==1 || /^Swap:/ {print "  " $0}'
    fi
    printf '\nReboot Required: '
    if [[ -f /var/run/reboot-required ]]; then
        printf '%sYES%s (manual reboot required; VPS Manager never auto-reboots)\n' "${CLR_YELLOW}" "${CLR_RESET}"
    else
        printf '%sNO%s\n' "${CLR_GREEN}" "${CLR_RESET}"
    fi
    printf 'Upgradable APT Packages: %s\n' "$(pkg_count_upgradable)"
}

sys_list_active_services() {
    if ! vpsm_cmd_exists systemctl; then
        log_error "systemctl not available."
        return 1
    fi
    systemctl list-units --type=service --state=running --no-pager
}

sys_top_processes() {
    if ! vpsm_cmd_exists ps; then
        log_error "ps not available."
        return 1
    fi
    printf '=== Top CPU ===\n'
    ps -eo pid,user,%cpu,%mem,comm --sort=-%cpu | head -n 11
    printf '\n=== Top RAM ===\n'
    ps -eo pid,user,%cpu,%mem,comm --sort=-%mem | head -n 11
}

sys_check_updates() {
    vpsm_set_log_context "system" "check-updates"
    pkg_update 1 || return 1
    apt list --upgradable 2>/dev/null || true
}

sys_upgrade_packages() {
    vpsm_set_log_context "system" "upgrade"
    vpsm_require_root || return 1
    if ! vpsm_confirm "Upgrade all upgradable system packages (no auto-reboot)?"; then
        log_info "System upgrade cancelled."
        return 0
    fi
    pkg_update 1 || return 1
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] DEBIAN_FRONTEND=noninteractive apt-get upgrade -y\n' >&2
        return 0
    fi
    DEBIAN_FRONTEND=noninteractive apt-get upgrade -y || {
        log_error "System package upgrade failed."
        return 1
    }
    log_success "System packages upgraded."
    if [[ -f /var/run/reboot-required ]]; then
        log_warn "A reboot is required to finish updates. Please schedule a manual reboot."
    fi
}

sys_create_swap() {
    local size="${1:-}"
    vpsm_set_log_context "system" "swap-create"
    vpsm_require_root || return 1

    if [[ -z "$size" ]]; then
        vpsm_prompt_input "Swap size (e.g. 1G, 2G, 4G)" "2G" size
    fi
    if [[ ! "$size" =~ ^[1-9][0-9]*[MG]$ ]]; then
        log_error "Invalid swap size '${size}'. Use format like 512M, 1G, 2G."
        return 1
    fi

    if [[ -f /swapfile ]]; then
        log_warn "/swapfile already exists. Disable/remove it before creating a new one."
        return 1
    fi

    log_info "Creating /swapfile of size ${size}..."
    vpsm_run fallocate -l "$size" /swapfile || vpsm_run dd if=/dev/zero of=/swapfile bs=1M count=1024 status=progress || return 1
    vpsm_run chmod 600 /swapfile || return 1
    vpsm_run mkswap /swapfile || return 1
    vpsm_run swapon /swapfile || return 1

    if ! grep -q '^/swapfile ' /etc/fstab 2>/dev/null; then
        backup_file /etc/fstab "system" >/dev/null || true
        if ! vpsm_is_dry_run; then
            printf '/swapfile none swap sw 0 0\n' >> /etc/fstab
        fi
    fi
    log_success "Swap (${size}) created and enabled."
}

sys_set_timezone() {
    local tz="${1:-}"
    vpsm_set_log_context "system" "timezone"
    vpsm_require_root || return 1
    if [[ -z "$tz" ]]; then
        vpsm_prompt_input "Timezone (e.g. Asia/Ho_Chi_Minh, UTC)" "UTC" tz
    fi
    if [[ ! "$tz" =~ ^[A-Za-z0-9_/+.-]+$ ]]; then
        log_error "Invalid timezone format: ${tz}"
        return 1
    fi
    vpsm_cmd_exists timedatectl || { log_error "timedatectl not available."; return 1; }
    vpsm_run timedatectl set-timezone "$tz" || {
        log_error "Failed to set timezone to ${tz}."
        return 1
    }
    log_success "Timezone set to ${tz}."
}

sys_view_logs() {
    local lines="${1:-50}"
    if vpsm_cmd_exists journalctl; then
        journalctl -n "$lines" --no-pager
    elif [[ -f /var/log/syslog ]]; then
        tail -n "$lines" /var/log/syslog
    else
        log_warn "No system log source found."
    fi
}

sys_cli() {
    local action="${1:-status}"
    shift || true
    case "$action" in
        status)   sys_status ;;
        updates)  sys_check_updates ;;
        upgrade)  sys_upgrade_packages ;;
        services) sys_list_active_services ;;
        ports)    net_list_listening_ports ;;
        top)      sys_top_processes ;;
        swap)     sys_create_swap "${1:-}" ;;
        timezone) sys_set_timezone "${1:-}" ;;
        logs)     sys_view_logs "${1:-50}" ;;
        *)
            printf 'Usage: vps-manager system {status|updates|upgrade|services|ports|top|swap <size>|timezone <tz>|logs [lines]}\n'
            return 1
            ;;
    esac
}

sys_menu() {
    local choice
    while true; do
        menu_header "SYSTEM MANAGEMENT"
        menu_print_item "1" "System Overview & Status"
        menu_print_item "2" "Check APT Updates"
        menu_print_item "3" "Upgrade System Packages"
        menu_print_item "4" "List Active Services"
        menu_print_item "5" "List Listening Ports"
        menu_print_item "6" "Top CPU / RAM Processes"
        menu_print_item "7" "Create Swap File"
        menu_print_item "8" "Set Timezone"
        menu_print_item "9" "View System Logs"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) sys_status; vpsm_pause ;;
            2) sys_check_updates; vpsm_pause ;;
            3) sys_upgrade_packages; vpsm_pause ;;
            4) sys_list_active_services; vpsm_pause ;;
            5) net_list_listening_ports; vpsm_pause ;;
            6) sys_top_processes; vpsm_pause ;;
            7) sys_create_swap; vpsm_pause ;;
            8) sys_set_timezone; vpsm_pause ;;
            9) sys_view_logs 50; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
