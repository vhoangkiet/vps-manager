# shellcheck shell=bash
# lib/validator.sh - Strict input validation to prevent injection and traversal

[[ -n "${_VPSM_VALIDATOR_LOADED:-}" ]] && return 0
readonly _VPSM_VALIDATOR_LOADED=1

validate_domain() {
    local domain="$1"
    [[ -n "$domain" && ${#domain} -le 253 ]] || return 1
    # Must not start/end with dot or hyphen; valid DNS labels 1..63 chars
    [[ "$domain" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$ ]]
}

validate_domain_or_localhost() {
    local domain="$1"
    [[ "$domain" == "localhost" ]] && return 0
    validate_domain "$domain"
}

validate_project_name() {
    local name="$1"
    [[ -n "$name" && ${#name} -le 64 ]] || return 1
    [[ "$name" == *".."* ]] && return 1
    [[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]]
}

validate_username() {
    local user="$1"
    [[ -n "$user" && ${#user} -le 32 ]] || return 1
    # Reject reserved dangerous usernames when creating app users
    case "$user" in
        root|daemon|bin|sys|sync|games|man|lp|mail|news|uucp|proxy|backup|list|irc|nobody)
            return 1
            ;;
    esac
    [[ "$user" =~ ^[a-z_][a-z0-9_-]*$ ]]
}

validate_port() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    local num=$((10#$port))
    [[ "$num" -ge 1 && "$num" -le 65535 ]]
}

validate_unprivileged_port() {
    local port="$1"
    validate_port "$port" || return 1
    local num=$((10#$port))
    [[ "$num" -ge 1024 && "$num" -le 65535 ]]
}

validate_php_version() {
    local ver="$1"
    [[ "$ver" =~ ^[78]\.[0-9]+$ ]]
}

validate_node_major() {
    local ver="$1"
    [[ "$ver" =~ ^(18|20|22|24|26)$ ]]
}

validate_pg_version() {
    local ver="$1"
    [[ "$ver" =~ ^(12|13|14|15|16|17|18)$ ]]
}

validate_semver() {
    local ver="$1"
    [[ "$ver" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?(-[a-zA-Z0-9._-]+)?$ ]]
}

validate_git_url() {
    local url="$1"
    [[ -n "$url" ]] || return 1
    # Reject whitespace or shell metacharacters
    if [[ "$url" =~ [[:space:]\;\&\|\$\`\<\>\(\)] ]]; then
        return 1
    fi
    # Allow https://, http://, ssh://, git@, and local file paths only if explicit file://
    [[ "$url" =~ ^(https?://|ssh://|git://|git@[a-zA-Z0-9._-]+:) ]]
}

validate_git_ref() {
    local ref="$1"
    [[ -n "$ref" && ${#ref} -le 128 ]] || return 1
    [[ "$ref" =~ ^[a-zA-Z0-9][a-zA-Z0-9._/-]*$ ]] || return 1
    [[ "$ref" != *".."* ]]
}

# Validate absolute path, forbid path traversal (..), control chars, and critical system roots
validate_safe_path() {
    local path="$1"
    [[ -n "$path" && "$path" == /* ]] || return 1
    [[ "$path" != *$'\n'* && "$path" != *$'\r'* ]] || return 1
    # Reject traversal segments
    if [[ "$path" =~ (^|/)\.\.(/|$) ]]; then
        return 1
    fi
    # Normalize trailing slash for comparison
    local clean="${path%/}"
    [[ -z "$clean" ]] && return 1
    case "$clean" in
        /|/bin|/boot|/dev|/etc|/lib|/lib64|/proc|/root|/run|/sbin|/sys|/usr|/var|/home)
            return 1
            ;;
    esac
    return 0
}

validate_db_name() {
    local name="$1"
    [[ -n "$name" && ${#name} -le 63 ]] || return 1
    [[ "$name" =~ ^[a-z][a-z0-9_]*$ ]]
}

validate_email() {
    local email="$1"
    [[ "$email" =~ ^[a-zA-Z0-9._%+-]+@([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,63}$ ]]
}

validate_cron_expression() {
    local expr="$1"
    # Support @reboot, @yearly, @annually, @monthly, @weekly, @daily, @midnight, @hourly
    case "$expr" in
        @reboot|@yearly|@annually|@monthly|@weekly|@daily|@midnight|@hourly)
            return 0
            ;;
    esac
    # Standard 5-field cron expression
    local f1 f2 f3 f4 f5 extra
    read -r f1 f2 f3 f4 f5 extra <<< "$expr"
    [[ -n "$f1" && -n "$f2" && -n "$f3" && -n "$f4" && -n "$f5" && -z "$extra" ]] || return 1

    local field_re='^[0-9*,/-]+$'
    [[ "$f1" =~ $field_re && "$f2" =~ $field_re && "$f3" =~ $field_re && "$f4" =~ $field_re && "$f5" =~ $field_re ]]
}

validate_cidr_or_ip() {
    local input="$1"
    if [[ "$input" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/([0-9]|[12][0-9]|3[0-2]))?$ ]]; then
        local ip="${input%%/*}"
        local IFS='.'
        local -a octets
        read -r -a octets <<< "$ip"
        local o
        for o in "${octets[@]}"; do
            [[ "$((10#$o))" -le 255 ]] || return 1
        done
        return 0
    fi
    return 1
}

validate_positive_int() {
    local val="$1"
    [[ "$val" =~ ^[0-9]+$ ]] && [[ "$((10#$val))" -ge 1 ]]
}

validate_size_spec() {
    local val="$1"
    [[ "$val" =~ ^[0-9]+[kKmMgG]?$ ]]
}

validate_ssh_pubkey() {
    local key="$1"
    [[ -n "$key" ]] || return 1
    # Single line only (prevent authorized_keys option/newline injection)
    [[ "$key" != *$'\n'* && "$key" != *$'\r'* ]] || return 1
    [[ "$key" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521)[[:space:]][A-Za-z0-9+/]+={0,3}([[:space:]].+)?$ ]]
}
