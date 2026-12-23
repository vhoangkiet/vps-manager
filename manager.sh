#!/usr/bin/env bash
# manager.sh - Main interactive menu loop and module loader (no recursive menus)

set -u -o pipefail

VPSM_ROOT="${VPSM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
export VPSM_ROOT

# shellcheck source=lib/common.sh
source "${VPSM_ROOT}/lib/common.sh"
vpsm_load_config
# shellcheck source=lib/logger.sh
source "${VPSM_ROOT}/lib/logger.sh"
# shellcheck source=lib/validator.sh
source "${VPSM_ROOT}/lib/validator.sh"
# shellcheck source=lib/lock.sh
source "${VPSM_ROOT}/lib/lock.sh"
# shellcheck source=lib/filesystem.sh
source "${VPSM_ROOT}/lib/filesystem.sh"
# shellcheck source=lib/package.sh
source "${VPSM_ROOT}/lib/package.sh"
# shellcheck source=lib/service.sh
source "${VPSM_ROOT}/lib/service.sh"
# shellcheck source=lib/security.sh
source "${VPSM_ROOT}/lib/security.sh"
# shellcheck source=lib/backup.sh
source "${VPSM_ROOT}/lib/backup.sh"
# shellcheck source=lib/network.sh
source "${VPSM_ROOT}/lib/network.sh"
# shellcheck source=lib/metadata.sh
source "${VPSM_ROOT}/lib/metadata.sh"
# shellcheck source=lib/menu.sh
source "${VPSM_ROOT}/lib/menu.sh"

# Load modules
for _mod in system nginx php composer nodejs pm2 ssl postgresql supervisor cron docker project backup ssh; do
    # shellcheck disable=SC1090
    source "${VPSM_ROOT}/modules/${_mod}.sh"
done
# Load deployment engine
for _dep in common laravel php nextjs nodejs static docker; do
    # shellcheck disable=SC1090
    source "${VPSM_ROOT}/deploy/${_dep}.sh"
done
unset _mod _dep

vpsm_self_update() {
    vpsm_set_log_context "core" "self-update"
    if [[ ! -d "${VPSM_ROOT}/.git" ]]; then
        log_warn "VPS Manager at ${VPSM_ROOT} is not a Git checkout. Pull latest release manually."
        return 1
    fi
    vpsm_require_root || return 1
    if ! vpsm_is_dry_run; then
        backup_directory_tar "${VPSM_ROOT}" "vps-manager-pre-update" "self-update" >/dev/null || true
    fi
    vpsm_run git -C "${VPSM_ROOT}" fetch --tags origin || { log_error "Git fetch failed."; return 1; }
    vpsm_run git -C "${VPSM_ROOT}" pull --ff-only origin "${VPSM_UPDATE_BRANCH:-main}" || {
        log_error "Self-update failed (local modifications or diverged branch). User config was not changed."
        return 1
    }
    log_success "VPS Manager updated to version $(vpsm_version)."
}

vpsm_main_menu() {
    local choice
    while true; do
        printf '\n'
        printf '%s==================================================%s\n' "${CLR_BLUE}" "${CLR_RESET}"
        printf '%s                 VPS MANAGER v%s%s\n' "${CLR_BOLD}" "$(vpsm_version)" "${CLR_RESET}"
        printf '%s==================================================%s\n\n' "${CLR_BLUE}" "${CLR_RESET}"
        sys_summary_line
        printf '\n'
        menu_print_item "1" "System Management"
        menu_print_item "2" "Nginx Management" "$(menu_status_badge "$(svc_status_label nginx)")"
        menu_print_item "3" "PHP Management"
        menu_print_item "4" "Certbot / SSL Management"
        menu_print_item "5" "Project & Deployment Management"
        menu_print_item "6" "Node.js / PM2 Management"
        menu_print_item "7" "Docker Management" "$(menu_status_badge "$(svc_status_label docker)")"
        menu_print_item "8" "Supervisor Management" "$(menu_status_badge "$(svc_status_label supervisor)")"
        menu_print_item "9" "Cron Job Management" "$(menu_status_badge "$(svc_status_label cron)")"
        menu_print_item "10" "PostgreSQL Management" "$(menu_status_badge "$(svc_status_label postgresql)")"
        menu_print_item "11" "Backup & Restore"
        menu_print_item "12" "SSH Key Management"
        menu_print_item "13" "Update VPS Manager"
        printf '\n'
        menu_print_item "0" "Exit"
        printf '\n%s==================================================%s\n' "${CLR_BLUE}" "${CLR_RESET}"
        menu_select_option "Select an option" choice

        case "$choice" in
            1)  sys_menu ;;
            2)  nginx_menu ;;
            3)  php_menu ;;
            4)  ssl_menu ;;
            5)  project_menu ;;
            6)  pm2_menu ;;
            7)  docker_menu ;;
            8)  sup_menu ;;
            9)  cron_menu ;;
            10) pg_menu ;;
            11) backup_menu ;;
            12) ssh_menu ;;
            13) vpsm_self_update; vpsm_pause ;;
            0)  printf 'Goodbye!\n'; return 0 ;;
            *)  log_warn "Invalid option: ${choice}" ;;
        esac
    done
}

vpsm_usage() {
    cat <<EOF
VPS Manager CLI v$(vpsm_version)

Usage:
  vps-manager [global-options]                        Launch interactive menu
  vps-manager [global-options] <module> <action> ...  Run CLI subcommand

Global Options:
  --dry-run          Preview actions without modifying the system
  --yes              Auto-confirm non-destructive prompts
  --non-interactive  Fail instead of prompting for input
  --no-color         Disable ANSI color output
  -v, --version      Show version
  -h, --help         Show this help message

Modules:
  system       {status|updates|upgrade|services|ports|top|swap|timezone|logs}
  nginx        {install|upgrade|status|start|stop|restart|reload|test|list|enable-site|disable-site|remove-site}
  php          {list|install|uninstall|default|ext-install|calc-fpm}
  node         {status|install|install-pnpm|install-yarn}
  ssl          {install|upgrade|list|issue|renew|dry-run|delete}
  project      {list|status|create|deploy|rollback|history|remove}
  docker       {install|images|containers|volumes|networks|df|logs|backup-vol|rm-vol|rm-net|cleanup}
  postgresql   {install|clusters|databases|roles|create-db|drop-db|backup|restore|tuning}
  backup       {configs|list}
  ssh          {list|add|remove|gen-deploy|gen-github|show-pub|test}
  self-update  Update VPS Manager CLI from Git
EOF
}

vpsm_dispatch() {
    # Parse global flags first
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)         VPSM_DRY_RUN=1; shift ;;
            --yes|-y)          VPSM_ASSUME_YES=1; shift ;;
            --non-interactive) VPSM_NON_INTERACTIVE=1; shift ;;
            --no-color)        NO_COLOR=1; vpsm_setup_colors; shift ;;
            -v|--version)      printf 'vps-manager %s\n' "$(vpsm_version)"; return 0 ;;
            -h|--help)         vpsm_usage; return 0 ;;
            --)                shift; break ;;
            -*)                log_error "Unknown option: $1"; vpsm_usage; return 1 ;;
            *)                 break ;;
        esac
    done

    if [[ $# -eq 0 ]]; then
        vpsm_main_menu
        return $?
    fi

    local module="$1"
    shift
    case "$module" in
        system)     sys_cli "$@" ;;
        nginx)      nginx_cli "$@" ;;
        php)        php_cli "$@" ;;
        node|nodejs) node_cli "$@" ;;
        ssl|certbot) ssl_cli "$@" ;;
        project)    project_cli "$@" ;;
        docker)     docker_cli "$@" ;;
        postgresql|pg) pg_cli "$@" ;;
        backup)
            local act="${1:-list}"
            case "$act" in
                configs) backup_all_configs ;;
                list)    backup_list ;;
                *) printf 'Usage: vps-manager backup {configs|list}\n'; return 1 ;;
            esac
            ;;
        ssh)        ssh_cli "$@" ;;
        self-update) vpsm_self_update ;;
        *)
            log_error "Unknown module: ${module}"
            vpsm_usage
            return 1
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    vpsm_dispatch "$@"
fi
