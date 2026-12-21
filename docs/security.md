# Security Guidelines

- **No `eval` / `source` on data**: Metadata and config files are parsed line-by-line with strict key allowlists.
- **Strict input validation**: Domains, project names, usernames, ports, Git URLs/refs, cron expressions, DB names, and paths are validated before use (path traversal and reserved system directories are blocked).
- **Least privilege**: Each project runs under an isolated Linux user (`app_<name>`). Composer, npm/pnpm/Yarn, PM2, and builds execute as that non-root user.
- **PostgreSQL safety**: App roles are created with `NOSUPERUSER NOCREATEDB NOCREATEROLE`, listening on `localhost` by default. SQL is piped via stdin to avoid exposing passwords in process arguments.
- **Secret protection**: Logger redacts passwords/tokens/URL credentials before writing logs. Secret `.env` files use mode `0640` and backup files use `0600`.
- **Safe defaults**: Never uses `chmod 777`, never auto-edits SSH or firewall rules, never auto-reboots, never drops databases or Docker volumes without explicit typed confirmation.
