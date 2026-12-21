# VPS Manager CLI

Công cụ CLI thuần Bash theo kiến trúc hybrid giúp tự động hóa cài đặt, cấu hình, triển khai và vận hành nhiều dự án trên VPS Ubuntu/Debian mà không cần web control panel bên thứ ba.

## Tính năng chính

- **Hybrid architecture:** Nginx, PHP-FPM, PostgreSQL, Certbot, Supervisor, Cron, Node.js/PM2 chạy trực tiếp trên host; Docker Engine + Compose cho ứng dụng container hóa.
- **Interactive menu & CLI automation:** Hỗ trợ cả menu vòng lặp không đệ quy lẫn subcommand trực tiếp (`vps-manager <module> <action>`).
- **Multi-project & release-based deployment:** Hỗ trợ Laravel, PHP, Next.js (SSR, Standalone, Static Export), Node.js, React/Vue/Vite SPA, Static website và Docker Compose.
- **An toàn & Bảo mật:** Không dùng `eval`/`source` với metadata, atomic file writes, backup trước khi sửa, `nginx -t` trước khi reload, rollback khi lỗi, `--dry-run`, không chạy app bằng root, không tự động `migrate`/`reboot`/xóa DB/xóa Docker volume.

## Cài đặt nhanh

### Cách 1: Cài qua APT Repository riêng (khuyên dùng sau khi publish GitHub Pages)

```bash
curl -fsSL https://vhoangkiet.github.io/vps-manager/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/vps-manager.gpg
echo "deb [signed-by=/usr/share/keyrings/vps-manager.gpg] https://vhoangkiet.github.io/vps-manager stable main" | sudo tee /etc/apt/sources.list.d/vps-manager.list
sudo apt update && sudo apt install -y vps-manager
```

Xem hướng dẫn cấu hình 1 lần tại [APT Repository Guide](docs/apt-repository.md).

### Cách 2: Cài trực tiếp từ Git

```bash
git clone https://github.com/vhoangkiet/vps-manager.git
cd vps-manager
sudo ./install.sh
```

Hoặc cài kèm stack profile:

```bash
sudo ./install.sh --profile laravel   # hoặc nextjs | nodejs | postgresql | docker | full
```

## Sử dụng nhanh

```bash
vps-manager                          # Mở menu tương tác
vps-manager --help                   # Xem trợ giúp
vps-manager --dry-run nginx reload   # Chế độ xem trước không sửa hệ thống
vps-manager system status
vps-manager nginx list
vps-manager php list
vps-manager project list
vps-manager project deploy my-app
vps-manager project rollback my-app
vps-manager postgresql databases
vps-manager docker containers
vps-manager ssl list
```

## Kiểm thử

```bash
bash tests/run_tests.sh
```

Với Bats & ShellCheck (trong Linux/CI):

```bash
shellcheck -x manager.sh install.sh uninstall.sh bin/vps-manager lib/*.sh modules/*.sh deploy/*.sh
bats tests/unit/
```

## Tài liệu

- [Architecture](docs/architecture.md)
- [Installation](docs/installation.md)
- [Deployment](docs/deployment.md)
- [Security](docs/security.md)
- [Compatibility Matrix](docs/compatibility.md)
- [Troubleshooting](docs/troubleshooting.md)

## License

MIT License
