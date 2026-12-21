# shellcheck shell=bash
# lib/logger.sh - Structured logging with level filtering and secret redaction

[[ -n "${_VPSM_LOGGER_LOADED:-}" ]] && return 0
readonly _VPSM_LOGGER_LOADED=1

VPSM_CURRENT_MODULE="${VPSM_CURRENT_MODULE:-core}"
VPSM_CURRENT_ACTION="${VPSM_CURRENT_ACTION:-general}"
VPSM_CURRENT_DEPLOY_ID="${VPSM_CURRENT_DEPLOY_ID:-}"

_vpsm_log_level_num() {
    case "${1^^}" in
        DEBUG)   printf '10' ;;
        INFO)    printf '20' ;;
        SUCCESS) printf '25' ;;
        WARNING|WARN) printf '30' ;;
        ERROR)   printf '40' ;;
        *)       printf '20' ;;
    esac
}

# Redact sensitive key=value patterns and bearer tokens before logging
vpsm_redact_secrets() {
    local input="$1"
    printf '%s' "$input" | sed -E \
        -e 's/((PASSWORD|PASSWD|SECRET|TOKEN|API_KEY|APP_KEY|PRIVATE_KEY|PGPASSWORD)[[:space:]]*=[[:space:]]*)[^[:space:]"'"'"']+/\1[REDACTED]/Ig' \
        -e 's/(Bearer[[:space:]]+)[A-Za-z0-9._-]+/\1[REDACTED]/Ig' \
        -e 's#(://[^:/[:space:]]+:)[^@/[:space:]]+(@)#\1[REDACTED]\2#g'
}

_vpsm_write_log() {
    local level="${1^^}"
    local message="$2"
    local exit_code="${3:-}"
    local safe_msg
    safe_msg="$(vpsm_redact_secrets "$message")"

    local min_num cur_num
    min_num="$(_vpsm_log_level_num "${VPSM_LOG_LEVEL:-INFO}")"
    cur_num="$(_vpsm_log_level_num "$level")"
    [[ "$cur_num" -lt "$min_num" ]] && return 0

    local ts
    ts="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

    local color=""
    case "$level" in
        DEBUG)   color="${CLR_DIM:-}" ;;
        INFO)    color="${CLR_CYAN:-}" ;;
        SUCCESS) color="${CLR_GREEN:-}" ;;
        WARNING) color="${CLR_YELLOW:-}" ;;
        ERROR)   color="${CLR_RED:-}" ;;
    esac

    local reset="${CLR_RESET:-}"
    if [[ "$level" == "ERROR" || "$level" == "WARNING" ]]; then
        printf '%s[%-7s]%s %s\n' "$color" "$level" "$reset" "$safe_msg" >&2
    else
        printf '%s[%-7s]%s %s\n' "$color" "$level" "$reset" "$safe_msg"
    fi

    # Write structured entry to log file if directory is writable (skip in dry-run if unwritable)
    local log_dir="${VPSM_LOG_DIR:-/var/log/vps-manager}"
    local log_file="${log_dir}/vps-manager.log"
    if [[ ! -d "$log_dir" ]]; then
        mkdir -p "$log_dir" 2>/dev/null || return 0
    fi
    if [[ -w "$log_dir" ]] && { [[ ! -e "$log_file" ]] || [[ -w "$log_file" ]]; }; then
        local extra=""
        [[ -n "${VPSM_CURRENT_DEPLOY_ID:-}" ]] && extra+=" deploy_id=${VPSM_CURRENT_DEPLOY_ID}"
        [[ -n "$exit_code" ]] && extra+=" exit_code=${exit_code}"
        printf '%s level=%s module=%s action=%s%s msg="%s"\n' \
            "$ts" "$level" "${VPSM_CURRENT_MODULE:-core}" "${VPSM_CURRENT_ACTION:-general}" "$extra" "${safe_msg//\"/\'}" \
            >> "$log_file" 2>/dev/null || true
    fi
}

log_debug()   { _vpsm_write_log "DEBUG" "$1" "${2:-}"; }
log_info()    { _vpsm_write_log "INFO" "$1" "${2:-}"; }
log_success() { _vpsm_write_log "SUCCESS" "$1" "${2:-}"; }
log_warn()    { _vpsm_write_log "WARNING" "$1" "${2:-}"; }
log_error()   { _vpsm_write_log "ERROR" "$1" "${2:-}"; }

vpsm_set_log_context() {
    VPSM_CURRENT_MODULE="${1:-core}"
    VPSM_CURRENT_ACTION="${2:-general}"
    VPSM_CURRENT_DEPLOY_ID="${3:-}"
}
