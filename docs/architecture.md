# Architecture

VPS Manager CLI follows a modular, layered Bash architecture:

1. **Entrypoints (`bin/vps-manager`, `manager.sh`)**: Parses global flags (`--dry-run`, `--yes`, `--non-interactive`, `--no-color`), loads libraries/modules, and dispatches either CLI subcommands or the iterative `while true` interactive menu.
2. **Core Libraries (`lib/`)**: Reusable pure helpers with include guards and zero circular dependencies (`common`, `logger`, `validator`, `lock`, `filesystem`, `package`, `service`, `security`, `backup`, `network`, `metadata`, `menu`).
3. **Service Modules (`modules/`)**: Manage host services (System, Nginx, PHP/FPM, Composer, Node.js, PM2, Certbot, PostgreSQL, Supervisor, Cron, Docker, Backup, Project).
4. **Deployment Engine (`deploy/`)**: Shared release-based workflow (`current -> releases/<id>`, `shared/`, `logs/`, `backups/`) with atomic symlink swap, locking, health check, and source-code rollback.
5. **Templates (`templates/`)**: Clean config templates rendered via pure Bash parameter expansion (`{{KEY}}`).
6. **Metadata Store**: Plain `KEY=VALUE` files in `/var/lib/vps-manager/projects/<name>.meta`, parsed safely without `source` or `eval`.
