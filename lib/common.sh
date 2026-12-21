# shellcheck shell=bash
# lib/common.sh - Core helpers, OS detection, colors, config loading, and dry-run wrapper

[[ -n "${_VPSM_COMMON_LOADED:-}" ]] && return 0
readonly _VPSM_COMMON_LOADED=1

# Determine project root if not already set
VPSM_ROOT="${VPSM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# Default runtime directories (can be overridden by config or env for testing)
VPSM_CONFIG_DIR="${VPSM_CONFIG_DIR:-/etc/vps-manager}"
VPSM_DATA_DIR="${VPSM_DATA_DIR:-/var/lib/vps-manager}"
VPSM_LOG_DIR="${VPSM_LOG_DIR:-/var/log/vps-manager}"
VPSM_BACKUP_DIR="${VPSM_BACKUP_DIR:-/var/backups/vps-manager}"
VPSM_LOCK_DIR="${VPSM_LOCK_DIR:-/var/lock/vps-manager}"
VPSM_PROJECTS_ROOT="${VPSM_PROJECTS_ROOT:-/var/www}"
VPSM_RELEASE_KEEP="${VPSM_RELEASE_KEEP:-5}"
VPSM_BACKUP_RETENTION_DAYS="${VPSM_BACKUP_RETENTION_DAYS:-14}"
VPSM_LOG_LEVEL="${VPSM_LOG_LEVEL:-INFO}"
VPSM_DRY_RUN="${VPSM_DRY_RUN:-0}"
VPSM_NON_INTERACTIVE="${VPSM_NON_INTERACTIVE:-0}"
VPSM_ASSUME_YES="${VPSM_ASSUME_YES:-0}"
VPSM_COLOR="${VPSM_COLOR:-auto}"
# shellcheck disable=SC2034
VPSM_MANAGED_MARKER="# Managed by VPS Manager CLI"

# Color setup (safe for non-color terminals and NO_COLOR)
vpsm_setup_colors() {
    local use_color=0
    if [[ -n "${NO_COLOR:-}" || "${VPSM_COLOR}" == "never" || "${TERM:-dumb}" == "dumb" ]]; then
        use_color=0
    elif [[ "${VPSM_COLOR}" == "always" ]]; then
        use_color=1
    elif [[ -t 1 ]]; then
        use_color=1
    fi

    if [[ "$use_color" -eq 1 ]]; then
        # shellcheck disable=SC2034
        CLR_RESET=$'\033[0m'
        # shellcheck disable=SC2034
        CLR_BOLD=$'\033[1m'
        # shellcheck disable=SC2034
        CLR_DIM=$'\033[2m'
        # shellcheck disable=SC2034
        CLR_RED=$'\033[0;31m'
        # shellcheck disable=SC2034
        CLR_GREEN=$'\033[0;32m'
        # shellcheck disable=SC2034
        CLR_YELLOW=$'\033[0;33m'
        # shellcheck disable=SC2034
        CLR_BLUE=$'\033[0;34m'
        # shellcheck disable=SC2034
        CLR_CYAN=$'\033[0;36m'
    else
        # shellcheck disable=SC2034
        CLR_RESET=""
        # shellcheck disable=SC2034
        CLR_BOLD=""
        # shellcheck disable=SC2034
        CLR_DIM=""
        # shellcheck disable=SC2034
        CLR_RED=""
        # shellcheck disable=SC2034
        CLR_GREEN=""
        # shellcheck disable=SC2034
        CLR_YELLOW=""
        # shellcheck disable=SC2034
        CLR_BLUE=""
        # shellcheck disable=SC2034
        CLR_CYAN=""
    fi
}

vpsm_setup_colors

# Safely parse a KEY=VALUE config file without executing code (no source/eval)
# Only assigns keys matching ^[A-Z_][A-Z0-9_]*$ from the allowlist or prefix VPSM_/NGINX_/SUPERVISOR_/CRON_
vpsm_load_kv_file() {
    local file="$1"
    [[ -f "$file" ]] || return 0

    local line key value
    while IFS= read -r line || [[ -n "$line" ]]; do
        # Strip CR for Windows line endings
        line="${line%$'\r'}"
        # Skip empty lines and comments
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        # Must match KEY=VALUE
        if [[ "$line" =~ ^[[:space:]]*([A-Z_][A-Z0-9_]*)=(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            value="${BASH_REMATCH[2]}"
            # Strip surrounding matching double or single quotes
            if [[ "$value" =~ ^\"(.*)\"$ ]]; then
                value="${BASH_REMATCH[1]}"
            elif [[ "$value" =~ ^\'(.*)\'$ ]]; then
                value="${BASH_REMATCH[1]}"
            fi
            # Only accept known prefixes to prevent overwriting arbitrary shell variables
            case "$key" in
                VPSM_*|NGINX_*|SUPERVISOR_*|CRON_*)
                    printf -v "$key" '%s' "$value"
                    ;;
            esac
        fi
    done < "$file"
}

vpsm_load_config() {
    local defaults="${VPSM_ROOT}/config/defaults.conf"
    local user_cfg="${VPSM_CONFIG_DIR}/config.conf"
    [[ -f "$defaults" ]] && vpsm_load_kv_file "$defaults"
    [[ -f "$user_cfg" ]] && vpsm_load_kv_file "$user_cfg"
    vpsm_setup_colors
}

vpsm_version() {
    if [[ -f "${VPSM_ROOT}/VERSION" ]]; then
        tr -d '[:space:]' < "${VPSM_ROOT}/VERSION"
    else
        printf '0.0.0\n'
    fi
}

vpsm_is_dry_run() {
    [[ "${VPSM_DRY_RUN:-0}" == "1" ]]
}

# Execute a command or print it when --dry-run is active
vpsm_run() {
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] %s\n' "$*" >&2
        return 0
    fi
    "$@"
}

vpsm_is_root() {
    [[ "${EUID:-$(id -u)}" -eq 0 ]]
}

vpsm_require_root() {
    if vpsm_is_dry_run; then
        return 0
    fi
    if ! vpsm_is_root; then
        if declare -f log_error >/dev/null 2>&1; then
            log_error "This operation requires root privileges. Please run with sudo."
        else
            printf 'ERROR: This operation requires root privileges. Please run with sudo.\n' >&2
        fi
        return 1
    fi
}

vpsm_cmd_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Detect OS info from /etc/os-release (or override file for unit testing)
vpsm_detect_os() {
    local os_release="${VPSM_OS_RELEASE_FILE:-/etc/os-release}"
    OS_ID="unknown"
    OS_VERSION_ID="unknown"
    OS_VERSION_CODENAME="unknown"
    OS_PRETTY_NAME="Unknown Linux"
    OS_ARCH="$(uname -m 2>/dev/null || printf 'unknown')"

    case "$OS_ARCH" in
        x86_64)  OS_DEB_ARCH="amd64" ;;
        aarch64|arm64) OS_DEB_ARCH="arm64" ;;
        armv7l)  OS_DEB_ARCH="armhf" ;;
        # shellcheck disable=SC2034
        *)       OS_DEB_ARCH="$OS_ARCH" ;;
    esac

    if [[ -f "$os_release" ]]; then
        local line key val
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
            if [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]]; then
                key="${BASH_REMATCH[1]}"
                val="${BASH_REMATCH[2]}"
                val="${val#\"}"
                val="${val%\"}"
                val="${val#\'}"
                val="${val%\'}"
                case "$key" in
                    ID) OS_ID="${val,,}" ;;
                    VERSION_ID) OS_VERSION_ID="$val" ;;
                    # shellcheck disable=SC2034
                    VERSION_CODENAME) OS_VERSION_CODENAME="${val,,}" ;;
                    # shellcheck disable=SC2034
                    PRETTY_NAME) OS_PRETTY_NAME="$val" ;;
                esac
            fi
        done < "$os_release"
    fi
}

vpsm_is_supported_os() {
    vpsm_detect_os
    case "${OS_ID}:${OS_VERSION_ID}" in
        ubuntu:20.04|ubuntu:22.04|ubuntu:24.04|ubuntu:26.04) return 0 ;;
        debian:11|debian:12|debian:13) return 0 ;;
        *) return 1 ;;
    esac
}

# Confirmation prompt respecting --yes and non-interactive mode
# Usage: vpsm_confirm "Delete project foo?" [default_no=0|1]
vpsm_confirm() {
    local prompt="${1:-Are you sure?}"
    local default_yes="${2:-0}"

    if [[ "${VPSM_ASSUME_YES:-0}" == "1" ]]; then
        return 0
    fi
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Auto-confirming preview: %s\n' "$prompt" >&2
        return 0
    fi
    if [[ "${VPSM_NON_INTERACTIVE:-0}" == "1" || ! -t 0 ]]; then
        return 1
    fi

    local hint="[y/N]"
    [[ "$default_yes" -eq 1 ]] && hint="[Y/n]"

    local reply
    read -r -p "${CLR_YELLOW}${prompt} ${hint}: ${CLR_RESET}" reply
    reply="${reply,,}"
    if [[ -z "$reply" ]]; then
        [[ "$default_yes" -eq 1 ]] && return 0 || return 1
    fi
    [[ "$reply" == "y" || "$reply" == "yes" ]]
}

# Strict confirmation requiring typing an exact phrase/name for destructive actions
vpsm_confirm_exact() {
    local prompt="$1"
    local expected="$2"

    if [[ "${VPSM_NON_INTERACTIVE:-0}" == "1" || ! -t 0 ]]; then
        return 1
    fi
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Destructive confirmation required (%s): %s\n' "$expected" "$prompt" >&2
        return 0
    fi

    local reply
    printf '%s\n' "${CLR_RED}${prompt}${CLR_RESET}"
    read -r -p "Type '${expected}' to confirm: " reply
    [[ "$reply" == "$expected" ]]
}

vpsm_pause() {
    if [[ "${VPSM_NON_INTERACTIVE:-0}" == "1" || ! -t 0 ]]; then
        return 0
    fi
    local _dummy
    read -r -p "${CLR_DIM}Press Enter to continue...${CLR_RESET}" _dummy
}

vpsm_prompt_input() {
    local _vpsm_prompt="$1"
    local _vpsm_default="${2:-}"
    local _vpsm_var_name="$3"
    local _vpsm_val=""

    if [[ -n "$_vpsm_default" ]]; then
        read -r -p "${_vpsm_prompt} [${_vpsm_default}]: " _vpsm_val
        _vpsm_val="${_vpsm_val:-$_vpsm_default}"
    else
        read -r -p "${_vpsm_prompt}: " _vpsm_val
    fi
    printf -v "$_vpsm_var_name" '%s' "$_vpsm_val"
}

vpsm_prompt_secret() {
    local _vpsm_prompt="$1"
    local _vpsm_var_name="$2"
    local _vpsm_val=""
    read -r -s -p "${_vpsm_prompt}: " _vpsm_val
    printf '\n' >&2
    printf -v "$_vpsm_var_name" '%s' "$_vpsm_val"
}

vpsm_timestamp() {
    date -u +"%Y%m%d_%H%M%S"
}

vpsm_iso_timestamp() {
    date -u +"%Y-%m-%dT%H:%M:%SZ"
}

# Escape replacement string for sed with | delimiter
vpsm_sed_escape() {
    printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'
}

# Render template file by replacing {{KEY}} placeholders safely
# Usage: vpsm_render_template <src_file> <dst_file> KEY1=VAL1 KEY2=VAL2 ...
vpsm_render_template() {
    local src="$1"
    local dst="$2"
    shift 2

    if [[ ! -f "$src" ]]; then
        printf 'Template not found: %s\n' "$src" >&2
        return 1
    fi

    local content
    content="$(cat "$src")"
    local pair key val
    for pair in "$@"; do
        key="${pair%%=*}"
        val="${pair#*=}"
        # Pure bash parameter expansion avoids sed injection / escaping bugs
        content="${content//\{\{${key}\}\}/${val}}"
    done

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Would render template %s -> %s\n' "$src" "$dst" >&2
        return 0
    fi

    local tmp_file
    tmp_file="$(mktemp "${dst}.tmp.XXXXXX")" || return 1
    if ! printf '%s\n' "$content" > "$tmp_file"; then
        rm -f "$tmp_file"
        return 1
    fi
    mv -f "$tmp_file" "$dst"
}
