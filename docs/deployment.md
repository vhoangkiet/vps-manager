# Deployment Guide

VPS Manager CLI uses a release-based directory structure:

```text
/var/www/<project>/
├── current -> releases/YYYYMMDD_HHMMSS
├── releases/
├── shared/
├── logs/
└── backups/
```

## Workflow
1. Acquire per-project deployment lock.
2. Validate config and available disk space.
3. Clone target branch/tag into a new release directory as the isolated app user.
4. Link persistent shared `.env` and `storage/` (Laravel).
5. Install dependencies and build (never as root).
6. Atomically swap `current` symlink.
7. Reload PHP-FPM / PM2 / Docker Compose.
8. Run HTTP health check (auto-rollback on Next.js health check failure).
9. Record deployment history and prune old releases according to `VPSM_RELEASE_KEEP`.

## Rollback
```bash
vps-manager project rollback <project-name>
```
Rollback switches source code back to the previous release. Database migrations are **never** rolled back automatically.
