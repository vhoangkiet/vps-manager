# shellcheck shell=bash
# modules/ssh.sh - SSH authorized_keys and project deploy key management
# Safety: NEVER modifies /etc/ssh/sshd_config and NEVER prints private keys.

[[ -n "${_VPSM_MOD_SSH_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_SSH_LOADED=1

_ssh_user_home() {
    local user="$1"
    local home=""
    if vpsm_cmd_exists getent; then
        home="$(getent passwd "$user" | cut -d: -f6)"
    fi
    if [[ -z "$home" ]]; then
        [[ "$user" == "root" ]] && home="/root" || home="/home/${user}"
    fi
    printf '%s\n' "$home"
}

_ssh_validate_target_user() {
    local user="$1"
    [[ "$user" == "root" ]] && return 0
    validate_username "$user"
}

ssh_list_keys() {
    local user="${1:-root}"
    _ssh_validate_target_user "$user" || { log_error "Invalid username: ${user}"; return 1; }

    local home auth_file
    home="$(_ssh_user_home "$user")"
    auth_file="${home}/.ssh/authorized_keys"

    if [[ ! -f "$auth_file" || ! -s "$auth_file" ]]; then
        printf 'No authorized_keys found for user %s (%s).\n' "$user" "$auth_file"
        return 0
    fi

    printf 'Authorized SSH keys for %s (%s):\n' "$user" "$auth_file"
    menu_divider
    local idx=0 line fp comment keytype
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        idx=$((idx + 1))
        keytype="$(printf '%s' "$line" | awk '{print $1}')"
        comment="$(printf '%s' "$line" | awk '{print $3}')"
        fp=""
        if vpsm_cmd_exists ssh-keygen; then
            fp="$(printf '%s\n' "$line" | ssh-keygen -lf - 2>/dev/null | awk '{print $2}' || true)"
        fi
        printf ' %2d. %-14s %-30s %s\n' "$idx" "${keytype:-key}" "${comment:-(no comment)}" "${fp:-}"
    done < "$auth_file"
}

ssh_add_key() {
    local user="${1:-root}"
    local pubkey="${2:-}"

    vpsm_set_log_context "ssh" "add-key"
    _ssh_validate_target_user "$user" || { log_error "Invalid username: ${user}"; return 1; }
    validate_ssh_pubkey "$pubkey" || {
        log_error "Invalid SSH public key format (expected single-line ssh-ed25519/ssh-rsa/ecdsa key)."
        return 1
    }

    local home ssh_dir auth_file
    home="$(_ssh_user_home "$user")"
    ssh_dir="${home}/.ssh"
    auth_file="${ssh_dir}/authorized_keys"

    if [[ -f "$auth_file" ]] && grep -qxF "$pubkey" "$auth_file" 2>/dev/null; then
        log_info "SSH public key already exists in ${auth_file}."
        return 0
    fi

    vpsm_require_root || return 1
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Would add SSH public key to %s (mode 0600)\n' "$auth_file" >&2
        return 0
    fi

    mkdir -p "$ssh_dir" || return 1
    chmod 0700 "$ssh_dir" || return 1
    [[ -f "$auth_file" ]] && backup_file "$auth_file" "ssh" >/dev/null || true

    local content=""
    [[ -f "$auth_file" ]] && content="$(cat "$auth_file")"$'\n'
    content+="${pubkey}"$'\n'

    fs_atomic_write "$auth_file" "$content" 0600 "${user}:${user}" || return 1
    chown "${user}:${user}" "$ssh_dir" 2>/dev/null || true
    log_success "Added SSH public key for user '${user}'."
}

ssh_remove_key() {
    local user="${1:-root}"
    local index="${2:-}"

    vpsm_set_log_context "ssh" "remove-key"
    _ssh_validate_target_user "$user" || { log_error "Invalid username: ${user}"; return 1; }
    validate_positive_int "$index" || { log_error "Invalid key number: ${index}"; return 1; }

    local home auth_file
    home="$(_ssh_user_home "$user")"
    auth_file="${home}/.ssh/authorized_keys"
    [[ -f "$auth_file" ]] || { log_error "No authorized_keys file for ${user}."; return 1; }

    local -a keys=()
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        keys+=("$line")
    done < "$auth_file"

    local total="${#keys[@]}"
    if [[ "$index" -gt "$total" ]]; then
        log_error "Key #${index} does not exist (total: ${total})."
        return 1
    fi

    if [[ "$total" -le 1 ]]; then
        if ! vpsm_confirm_exact "WARNING: This is the LAST authorized SSH key for '${user}'. You may lose SSH access! Continue?" "REMOVE LAST KEY"; then
            log_info "Cancelled removing last SSH key."
            return 0
        fi
    else
        if ! vpsm_confirm "Remove SSH key #${index} for user '${user}'?"; then
            return 0
        fi
    fi

    vpsm_require_root || return 1
    backup_file "$auth_file" "ssh" >/dev/null || true

    local new_content="" i=0
    for line in "${keys[@]}"; do
        i=$((i + 1))
        [[ "$i" -eq "$index" ]] && continue
        new_content+="${line}"$'\n'
    done

    fs_atomic_write "$auth_file" "$new_content" 0600 "${user}:${user}" || return 1
    log_success "Removed SSH key #${index} for user '${user}'."
}

ssh_generate_deploy_key() {
    local name="${1:-}"
    local user="${2:-root}"

    vpsm_set_log_context "ssh" "gen-deploy-key"
    validate_project_name "$name" || { log_error "Invalid key/project name: ${name}"; return 1; }
    _ssh_validate_target_user "$user" || { log_error "Invalid username: ${user}"; return 1; }
    vpsm_cmd_exists ssh-keygen || { log_error "ssh-keygen is not installed."; return 1; }

    local home ssh_dir key_path
    home="$(_ssh_user_home "$user")"
    ssh_dir="${home}/.ssh"
    key_path="${ssh_dir}/deploy_${name}_ed25519"

    if [[ -f "$key_path" ]]; then
        log_warn "Deploy key already exists: ${key_path}"
        printf 'Public key:\n'
        cat "${key_path}.pub"
        return 0
    fi

    vpsm_require_root || return 1
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] ssh-keygen -t ed25519 -N "" -C "vpsm-deploy-%s" -f %s\n' "$name" "$key_path" >&2
        return 0
    fi

    mkdir -p "$ssh_dir" || return 1
    chmod 0700 "$ssh_dir" || return 1
    chown "${user}:${user}" "$ssh_dir" 2>/dev/null || true

    ssh-keygen -q -t ed25519 -N "" -C "vpsm-deploy-${name}" -f "$key_path" || {
        log_error "Failed to generate SSH deploy key."
        return 1
    }
    chmod 0600 "$key_path"
    chmod 0644 "${key_path}.pub"
    chown "${user}:${user}" "$key_path" "${key_path}.pub" 2>/dev/null || true

    log_success "Generated Ed25519 deploy key: ${key_path}"
    printf '\nCopy this PUBLIC key to GitHub / GitLab Deploy Keys:\n'
    menu_divider
    cat "${key_path}.pub"
    menu_divider
}

ssh_show_deploy_pubkey() {
    local name="${1:-}"
    local user="${2:-root}"
    validate_project_name "$name" || { log_error "Invalid key/project name: ${name}"; return 1; }
    _ssh_validate_target_user "$user" || { log_error "Invalid username: ${user}"; return 1; }

    local pub_path
    pub_path="$(_ssh_user_home "$user")/.ssh/deploy_${name}_ed25519.pub"
    [[ -f "$pub_path" ]] || { log_error "Deploy public key not found: ${pub_path}"; return 1; }
    cat "$pub_path"
}

ssh_test_connection() {
    local host="${1:-github.com}"
    local user="${2:-root}"
    local key_name="${3:-}"

    validate_domain "$host" || { log_error "Invalid host: ${host}"; return 1; }
    _ssh_validate_target_user "$user" || { log_error "Invalid username: ${user}"; return 1; }

    local -a args=(ssh -o BatchMode=yes -o ConnectTimeout=8 -T)
    if [[ -n "$key_name" ]]; then
        validate_project_name "$key_name" || { log_error "Invalid deploy key name: ${key_name}"; return 1; }
        local key_path
        key_path="$(_ssh_user_home "$user")/.ssh/deploy_${key_name}_ed25519"
        [[ -f "$key_path" ]] || { log_error "Deploy key not found: ${key_path}"; return 1; }
        args+=(-i "$key_path" -o IdentitiesOnly=yes)
    fi
    args+=("git@${host}")

    if vpsm_is_dry_run; then
        printf '[DRY-RUN] %s\n' "${args[*]}" >&2
        return 0
    fi
    "${args[@]}" 2>&1 || true
}

ssh_cli() {
    local action="${1:-list}"
    shift || true
    case "$action" in
        list)       ssh_list_keys "${1:-root}" ;;
        add)        ssh_add_key "${1:-root}" "${2:-}" ;;
        remove)     ssh_remove_key "${1:-root}" "${2:-}" ;;
        gen-deploy) ssh_generate_deploy_key "${1:-}" "${2:-root}" ;;
        show-pub)   ssh_show_deploy_pubkey "${1:-}" "${2:-root}" ;;
        test)       ssh_test_connection "${1:-github.com}" "${2:-root}" "${3:-}" ;;
        *)
            printf 'Usage: vps-manager ssh {list [user]|add <user> "<pubkey>"|remove <user> <index>|gen-deploy <name> [user]|show-pub <name> [user]|test [host] [user] [key_name]}\n'
            return 1
            ;;
    esac
}

ssh_menu() {
    local choice user pubkey idx name host
    while true; do
        menu_header "SSH KEY MANAGEMENT"
        printf 'Note: /etc/ssh/sshd_config is never modified automatically.\n\n'
        menu_print_item "1" "List Authorized SSH Keys"
        menu_print_item "2" "Add Authorized SSH Public Key"
        menu_print_item "3" "Remove Authorized SSH Key"
        menu_print_item "4" "Generate Ed25519 Deploy Key"
        menu_print_item "5" "Show Deploy Public Key"
        menu_print_item "6" "Test Git SSH Connection"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1)
                vpsm_prompt_input "Linux user" "root" user
                ssh_list_keys "$user"; vpsm_pause ;;
            2)
                vpsm_prompt_input "Linux user" "root" user
                vpsm_prompt_input "Paste SSH public key" "" pubkey
                ssh_add_key "$user" "$pubkey"; vpsm_pause ;;
            3)
                vpsm_prompt_input "Linux user" "root" user
                ssh_list_keys "$user"
                vpsm_prompt_input "Key number to remove" "" idx
                ssh_remove_key "$user" "$idx"; vpsm_pause ;;
            4)
                vpsm_prompt_input "Project / key name" "" name
                vpsm_prompt_input "Linux user" "root" user
                ssh_generate_deploy_key "$name" "$user"; vpsm_pause ;;
            5)
                vpsm_prompt_input "Project / key name" "" name
                vpsm_prompt_input "Linux user" "root" user
                ssh_show_deploy_pubkey "$name" "$user"; vpsm_pause ;;
            6)
                vpsm_prompt_input "Git host" "github.com" host
                vpsm_prompt_input "Linux user" "root" user
                vpsm_prompt_input "Deploy key name (optional)" "" name
                ssh_test_connection "$host" "$user" "$name"; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
