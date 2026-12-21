# shellcheck shell=bash
# lib/service.sh - Systemd service management helpers

[[ -n "${_VPSM_SERVICE_LOADED:-}" ]] && return 0
readonly _VPSM_SERVICE_LOADED=1

svc_exists() {
    local svc="$1"
    vpsm_cmd_exists systemctl || return 1
    systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q "^${svc}\.service"
}

svc_is_active() {
    local svc="$1"
    vpsm_cmd_exists systemctl || return 1
    systemctl is-active --quiet "$svc" 2>/dev/null
}

svc_is_enabled() {
    local svc="$1"
    vpsm_cmd_exists systemctl || return 1
    systemctl is-enabled --quiet "$svc" 2>/dev/null
}

svc_status_label() {
    local svc="$1"
    if ! vpsm_cmd_exists systemctl; then
        printf 'unknown'
        return 0
    fi
    if svc_is_active "$svc"; then
        printf 'active'
    elif svc_exists "$svc"; then
        printf 'inactive'
    else
        printf 'not-installed'
    fi
}

svc_action() {
    local action="$1"
    local svc="$2"

    case "$action" in
        start|stop|restart|reload|enable|disable) ;;
        *)
            log_error "Unsupported service action: ${action}"
            return 1
            ;;
    esac

    vpsm_require_root || return 1
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] systemctl %s %s\n' "$action" "$svc" >&2
        return 0
    fi
    if ! vpsm_cmd_exists systemctl; then
        log_error "systemctl is not available on this system."
        return 1
    fi

    log_info "Service ${svc}: ${action}"

    systemctl "$action" "$svc" || {
        log_error "Failed to ${action} service ${svc}."
        return 1
    }
    log_success "Service ${svc} ${action} succeeded."
}

svc_show_status() {
    local svc="$1"
    if ! vpsm_cmd_exists systemctl; then
        log_error "systemctl is not available on this system."
        return 1
    fi
    systemctl status "$svc" --no-pager -l || true
}
