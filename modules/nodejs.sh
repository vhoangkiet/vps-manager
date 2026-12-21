# shellcheck shell=bash
# modules/nodejs.sh - Node.js (NodeSource APT) & npm/pnpm/Yarn management

[[ -n "${_VPSM_MOD_NODEJS_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_NODEJS_LOADED=1

node_is_installed() {
    vpsm_cmd_exists node
}

node_version() {
    if node_is_installed; then
        node -v 2>/dev/null
    else
        printf 'not-installed'
    fi
}

node_install_major() {
    local major="${1:-${VPSM_DEFAULT_NODE_MAJOR:-22}}"
    vpsm_set_log_context "nodejs" "install"
    validate_node_major "$major" || { log_error "Invalid Node.js major version: ${major} (supported: 18, 20, 22, 24, 26)"; return 1; }

    pkg_install ca-certificates curl gnupg || return 1

    log_info "Configuring official NodeSource APT repository for Node.js ${major}.x..."
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Configure NodeSource repo node_%s.x and install nodejs\n' "$major" >&2
        return 0
    fi

    mkdir -p /etc/apt/keyrings
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
        | gpg --dearmor --yes -o /etc/apt/keyrings/nodesource.gpg || {
        log_error "Failed to fetch NodeSource GPG key."
        return 1
    }
    fs_atomic_write "/etc/apt/sources.list.d/nodesource.list" \
        "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${major}.x nodistro main"$'\n' \
        0644 || return 1

    pkg_update 1 || return 1
    pkg_install nodejs || return 1
    log_success "Node.js installed: $(node_version)"
}

node_install_pnpm() {
    node_is_installed || { log_error "Node.js must be installed first."; return 1; }
    vpsm_require_root || return 1
    if vpsm_cmd_exists corepack; then
        vpsm_run corepack enable && vpsm_run corepack prepare pnpm@latest --activate
    else
        vpsm_run npm install -g pnpm
    fi
    log_success "pnpm installed."
}

node_install_yarn() {
    node_is_installed || { log_error "Node.js must be installed first."; return 1; }
    vpsm_require_root || return 1
    if vpsm_cmd_exists corepack; then
        vpsm_run corepack enable && vpsm_run corepack prepare yarn@stable --activate
    else
        vpsm_run npm install -g yarn
    fi
    log_success "Yarn installed."
}

node_detect_package_manager() {
    local dir="$1"
    if [[ -f "${dir}/pnpm-lock.yaml" ]]; then
        printf 'pnpm\n'
    elif [[ -f "${dir}/yarn.lock" ]]; then
        printf 'yarn\n'
    else
        printf 'npm\n'
    fi
}

node_cli() {
    local action="${1:-status}"
    shift || true
    case "$action" in
        status)
            printf 'Node.js : %s\n' "$(node_version)"
            printf 'npm     : %s\n' "$(npm -v 2>/dev/null || printf 'not-installed')"
            printf 'pnpm    : %s\n' "$(pnpm -v 2>/dev/null || printf 'not-installed')"
            printf 'Yarn    : %s\n' "$(yarn -v 2>/dev/null || printf 'not-installed')"
            printf 'PM2     : %s\n' "$(pm2 -v 2>/dev/null || printf 'not-installed')"
            ;;
        install)      node_install_major "${1:-22}" ;;
        install-pnpm) node_install_pnpm ;;
        install-yarn) node_install_yarn ;;
        *)
            printf 'Usage: vps-manager node {status|install <major>|install-pnpm|install-yarn}\n'
            return 1
            ;;
    esac
}
