# Compatibility Matrix

| OS | Codename | Architectures | PHP (Sury) | PostgreSQL (PGDG) | Docker Engine | NodeSource |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Ubuntu 22.04 LTS | `jammy` | `amd64`, `arm64` | 8.1–8.4 | 13–17 | Official APT | 18, 20, 22, 24 |
| Ubuntu 24.04 LTS | `noble` | `amd64`, `arm64` | 8.1–8.4 | 14–17 | Official APT | 18, 20, 22, 24 |
| Debian 12 | `bookworm` | `amd64`, `arm64` | 8.1–8.4 | 13–17 | Official APT | 18, 20, 22, 24 |
| Debian 13 | `trixie` | `amd64`, `arm64` | Check APT | Check APT | Official APT | 20, 22, 24 |

> VPS Manager CLI always checks `apt-cache policy <package>` before installing versioned packages.
