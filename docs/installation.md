# Installation & Uninstallation

## Supported Systems
Ubuntu 20.04 / 22.04 / 24.04 / 26.04 LTS and Debian 11 / 12 / 13 (`amd64`, `arm64`).

## Install
```bash
sudo ./install.sh
```

Preview without modifying the system:
```bash
sudo ./install.sh --dry-run --profile laravel
```

The installer is idempotent and can be re-run safely. It creates:
- `/opt/vps-manager`
- `/usr/local/bin/vps-manager`
- `/etc/vps-manager/config.conf`
- `/var/lib/vps-manager/{projects,history}`
- `/var/log/vps-manager`
- `/var/backups/vps-manager`

## Uninstall
```bash
sudo ./uninstall.sh
```
By default, uninstalling removes only the CLI binary and `/opt/vps-manager`. Nginx, PHP, PostgreSQL, Docker, Node.js, projects, databases, logs, and backups are preserved.
