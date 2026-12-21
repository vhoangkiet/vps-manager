# shellcheck shell=bash
# modules/docker.sh - Docker Engine, Compose, images, containers, volumes, networks & safe cleanup

[[ -n "${_VPSM_MOD_DOCKER_LOADED:-}" ]] && return 0
readonly _VPSM_MOD_DOCKER_LOADED=1

docker_is_installed() {
    vpsm_cmd_exists docker
}

docker_install() {
    vpsm_set_log_context "docker" "install"
    vpsm_detect_os
    case "$OS_ID" in
        ubuntu|debian) ;;
        *) log_error "Unsupported OS for Docker install: ${OS_ID}"; return 1 ;;
    esac
    pkg_install ca-certificates curl gnupg || return 1

    log_info "Configuring official Docker Engine APT repository for ${OS_ID} (${OS_VERSION_CODENAME})..."
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Configure download.docker.com/linux/%s repo and install docker-ce\n' "$OS_ID" >&2
        return 0
    fi

    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL "https://download.docker.com/linux/${OS_ID}/gpg" -o /etc/apt/keyrings/docker.asc || {
        log_error "Failed to download Docker GPG key."
        return 1
    }
    chmod a+r /etc/apt/keyrings/docker.asc
    fs_atomic_write "/etc/apt/sources.list.d/docker.list" \
        "deb [arch=${OS_DEB_ARCH} signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${OS_ID} ${OS_VERSION_CODENAME} stable"$'\n' \
        0644 || return 1

    pkg_update 1 || return 1
    pkg_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || return 1
    svc_action enable docker || true
    svc_action start docker || true
    log_success "Docker Engine + Compose plugin installed."
}

docker_require() {
    docker_is_installed || { log_error "Docker is not installed."; return 1; }
}

docker_backup_volume() {
    local vol="$1"
    docker_require || return 1
    [[ "$vol" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || { log_error "Invalid volume name: ${vol}"; return 1; }
    local ts dst_dir dst
    ts="$(vpsm_timestamp)"
    dst_dir="${VPSM_BACKUP_DIR}/docker-volumes"
    dst="${dst_dir}/${vol}_${ts}.tar.gz"
    if vpsm_is_dry_run; then
        printf '[DRY-RUN] Backup docker volume %s -> %s\n' "$vol" "$dst" >&2
        return 0
    fi
    mkdir -p "$dst_dir" || return 1
    chmod 0700 "$dst_dir" 2>/dev/null || true
    docker run --rm -v "${vol}:/data:ro" -v "${dst_dir}:/backup" alpine \
        tar -czf "/backup/$(basename "$dst")" -C /data . || {
        rm -f "$dst"
        log_error "Failed to backup Docker volume '${vol}'."
        return 1
    }
    chmod 0600 "$dst" 2>/dev/null || true
    log_success "Docker volume '${vol}' backed up to ${dst}"
}

docker_remove_volume() {
    local vol="$1"
    docker_require || return 1
    if ! vpsm_confirm_exact "WARNING: Volume '${vol}' may contain persistent database data. Remove permanently?" "DELETE VOLUME ${vol}"; then
        return 0
    fi
    vpsm_run docker volume rm "$vol"
}

docker_remove_network() {
    local net="$1"
    docker_require || return 1
    case "$net" in
        bridge|host|none)
            log_error "Refusing to remove default Docker network '${net}'."
            return 1
            ;;
    esac
    vpsm_run docker network rm "$net"
}

docker_safe_cleanup() {
    docker_require || return 1
    docker system df
    if vpsm_confirm "Prune unused images and stopped containers (volumes will NOT be deleted)?"; then
        vpsm_run docker container prune -f
        vpsm_run docker image prune -f
    fi
    if vpsm_confirm_exact "SEPARATE CONFIRMATION: Prune unused Docker VOLUMES (can destroy persistent data)?" "PRUNE VOLUMES"; then
        vpsm_run docker volume prune -f
    fi
}

docker_cli() {
    local action="${1:-containers}"
    shift || true
    case "$action" in
        install)    docker_install ;;
        images)     docker_require && docker images ;;
        containers) docker_require && docker ps -a ;;
        volumes)    docker_require && docker volume ls ;;
        networks)   docker_require && docker network ls ;;
        df)         docker_require && docker system df ;;
        logs)       docker_require && docker logs --tail 100 "${1:-}" ;;
        backup-vol) docker_backup_volume "${1:-}" ;;
        rm-vol)     docker_remove_volume "${1:-}" ;;
        rm-net)     docker_remove_network "${1:-}" ;;
        cleanup)    docker_safe_cleanup ;;
        *)
            printf 'Usage: vps-manager docker {install|images|containers|volumes|networks|df|logs <c>|backup-vol <v>|rm-vol <v>|rm-net <n>|cleanup}\n'
            return 1
            ;;
    esac
}

docker_menu() {
    local choice target
    while true; do
        menu_header "DOCKER MANAGEMENT"
        printf 'Docker: %s\n\n' "$(menu_status_badge "$(svc_status_label docker)")"
        menu_print_item "1" "Install Docker Engine + Compose"
        menu_print_item "2" "List Images"
        menu_print_item "3" "List Containers (all)"
        menu_print_item "4" "View Container Logs"
        menu_print_item "5" "List Volumes"
        menu_print_item "6" "Backup Volume"
        menu_print_item "7" "Remove Volume (Danger)"
        menu_print_item "8" "List Networks"
        menu_print_item "9" "Docker Disk Usage"
        menu_print_item "10" "Safe Cleanup / Prune"
        menu_print_item "0" "Back"
        menu_select_option "Select an option" choice

        case "$choice" in
            1) docker_install; vpsm_pause ;;
            2) docker_cli images; vpsm_pause ;;
            3) docker_cli containers; vpsm_pause ;;
            4) vpsm_prompt_input "Container name/ID" "" target; docker_cli logs "$target"; vpsm_pause ;;
            5) docker_cli volumes; vpsm_pause ;;
            6) vpsm_prompt_input "Volume name" "" target; docker_backup_volume "$target"; vpsm_pause ;;
            7) vpsm_prompt_input "Volume name to remove" "" target; docker_remove_volume "$target"; vpsm_pause ;;
            8) docker_cli networks; vpsm_pause ;;
            9) docker_cli df; vpsm_pause ;;
            10) docker_safe_cleanup; vpsm_pause ;;
            0) return 0 ;;
            *) log_warn "Invalid option: ${choice}" ;;
        esac
    done
}
