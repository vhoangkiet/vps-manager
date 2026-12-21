# Integration Testing Guide

Integration tests must be executed inside a disposable Ubuntu/Debian VM or systemd-enabled container — **never** on a production server.

Recommended checks:
1. Run `sudo ./install.sh` twice (verify idempotency).
2. Run `sudo ./install.sh --dry-run --profile laravel`.
3. Install Nginx, PHP 8.3, Composer, PostgreSQL 16, Node.js 22, PM2, Certbot, Supervisor, Cron, Docker Engine.
4. Create and deploy test projects (Laravel, PHP, Next.js SSR/Standalone/Static, Node.js, SPA, Docker).
5. Test PostgreSQL backup/restore and project rollback.
6. Test SSL issuance with `--staging` (`vps-manager ssl issue test.example.com admin@example.com 1`).
7. Verify failure handling (invalid domain, duplicate port, invalid Nginx config rollback, missing `output: 'standalone'`).
