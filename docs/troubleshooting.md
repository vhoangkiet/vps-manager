# Troubleshooting

- **Nginx reload aborted**: Run `vps-manager nginx test` to view the exact syntax error. Existing backups are stored in `/var/backups/vps-manager/nginx/`.
- **Logs**: Check `/var/log/vps-manager/vps-manager.log` for timestamped module/action/exit logs (secrets are redacted).
- **SSL issuance failed**: Confirm DNS A record points to this VPS, ports `80`/`443` are reachable, and test with staging mode (`vps-manager ssl issue domain.com admin@domain.com 1`).
- **Next.js standalone missing `server.js`**: Ensure `output: 'standalone'` is enabled in `next.config.*` (VPS Manager will not modify your source code automatically).
- **Lock timeout**: Check `/var/lock/vps-manager/` if a previous deploy was killed abruptly.
