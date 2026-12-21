# shellcheck shell=bash
# lib/network.sh - Port checks, DNS lookup, HTTP health checks

[[ -n "${_VPSM_NETWORK_LOADED:-}" ]] && return 0
readonly _VPSM_NETWORK_LOADED=1

net_port_in_use() {
    local port="$1"
    validate_port "$port" || return 1
    if vpsm_cmd_exists ss; then
        ss -ltnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}$"
    elif vpsm_cmd_exists netstat; then
        netstat -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}$"
    else
        return 1
    fi
}

net_list_listening_ports() {
    if vpsm_cmd_exists ss; then
        ss -lntup 2>/dev/null || ss -lntu 2>/dev/null
    elif vpsm_cmd_exists netstat; then
        netstat -lntup 2>/dev/null || netstat -lntu 2>/dev/null
    else
        log_warn "Neither ss nor netstat is available."
        return 1
    fi
}

net_get_public_ip() {
    local ip=""
    if vpsm_cmd_exists hostname; then
        ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
    fi
    if [[ -z "$ip" ]] && vpsm_cmd_exists ip; then
        ip="$(ip -4 addr show scope global 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1 | head -n1)"
    fi
    printf '%s\n' "${ip:-unknown}"
}

net_resolve_domain() {
    local domain="$1"
    validate_domain "$domain" || return 1
    if vpsm_cmd_exists dig; then
        dig +short A "$domain" 2>/dev/null | head -n1
    elif vpsm_cmd_exists getent; then
        getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1}' | head -n1
    elif vpsm_cmd_exists host; then
        host -t A "$domain" 2>/dev/null | awk '/has address/ {print $4}' | head -n1
    else
        return 1
    fi
}

net_http_health_check() {
    local url="$1"
    local retries="${2:-5}"
    local delay="${3:-2}"
    local expected_max="${4:-399}"

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Health check %s\n' "$url" >&2
        return 0
    fi

    if ! vpsm_cmd_exists curl; then
        log_warn "curl not installed; skipping HTTP health check."
        return 0
    fi

    local attempt=1 code=""
    while [[ "$attempt" -le "$retries" ]]; do
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url" 2>/dev/null || printf '000')"
        if [[ "$code" =~ ^[0-9]+$ && "$code" -ge 200 && "$code" -le "$expected_max" ]]; then
            log_success "Health check passed (${code}): ${url}"
            return 0
        fi
        log_debug "Health check attempt ${attempt}/${retries} got HTTP ${code} for ${url}"
        sleep "$delay"
        attempt=$((attempt + 1))
    done

    log_error "Health check failed after ${retries} attempts (last HTTP ${code}): ${url}"
    return 1
}
