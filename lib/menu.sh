# shellcheck shell=bash
# lib/menu.sh - Interactive CLI rendering helpers (pure Bash with optional Gum support)

[[ -n "${_VPSM_MENU_LOADED:-}" ]] && return 0
readonly _VPSM_MENU_LOADED=1

menu_header() {
    local title="$1"
    printf '\n'
    printf '%s==================================================%s\n' "${CLR_BLUE}" "${CLR_RESET}"
    printf '%s  %s%s\n' "${CLR_BOLD}" "$title" "${CLR_RESET}"
    printf '%s==================================================%s\n' "${CLR_BLUE}" "${CLR_RESET}"
}

menu_divider() {
    printf '%s--------------------------------------------------%s\n' "${CLR_DIM}" "${CLR_RESET}"
}

menu_print_item() {
    local num="$1"
    local label="$2"
    local badge="${3:-}"
    if [[ -n "$badge" ]]; then
        printf ' %2s. %-32s %s\n' "$num" "$label" "$badge"
    else
        printf ' %2s. %s\n' "$num" "$label"
    fi
}

menu_select_option() {
    local prompt="${1:-Select an option}"
    local __out_var="$2"
    local choice=""
    printf '\n'
    read -r -p "${CLR_CYAN}${prompt}: ${CLR_RESET}" choice || choice="0"
    choice="${choice//[[:space:]]/}"
    printf -v "$__out_var" '%s' "$choice"
}

menu_status_badge() {
    local status="$1"
    case "$status" in
        active|running|installed|ok)
            printf '%s[%s]%s' "${CLR_GREEN}" "$status" "${CLR_RESET}"
            ;;
        inactive|stopped|warning)
            printf '%s[%s]%s' "${CLR_YELLOW}" "$status" "${CLR_RESET}"
            ;;
        not-installed|missing|failed|error)
            printf '%s[%s]%s' "${CLR_RED}" "$status" "${CLR_RESET}"
            ;;
        *)
            printf '[%s]' "$status"
            ;;
    esac
}
