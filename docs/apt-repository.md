# Hướng dẫn triển khai APT Repository riêng (GitHub Pages)

Repository APT tĩnh cho `vps-manager` được tự động đóng gói `.deb` và publish lên GitHub Pages qua workflow [.github/workflows/release-apt.yml](../.github/workflows/release-apt.yml).

## 1. Cấu hình 1 lần trên GitHub

1. Vào **Settings → Pages → Build and deployment → Source**: chọn **GitHub Actions**.
2. Tạo GPG key (trên máy local) để ký APT repository:

```bash
gpg --full-generate-key
# Ghi nhớ KEY_ID (16 hoặc 40 ký tự hex)
gpg --armor --export-secret-keys <KEY_ID>
```

3. Thêm 2 Repository Secrets trong **Settings → Secrets and variables → Actions**:
   - `APT_GPG_KEY_ID`: mã `KEY_ID` của GPG key.
   - `APT_GPG_PRIVATE_KEY`: nội dung private key đã export ở bước 2.

*(Không bao giờ commit private key vào Git repository.)*

## 2. Phát hành phiên bản mới

Mỗi khi đẩy tag `v*` (ví dụ `v1.0.0`):

```bash
git tag v1.0.0
git push origin v1.0.0
```

GitHub Actions sẽ tự động:
- Build `vps-manager_1.0.0_all.deb` + file checksum `.sha256`
- Tạo GitHub Release đính kèm file `.deb`
- Build và ký APT repository (`Release`, `InRelease`, `Release.gpg`, `gpg.key`)
- Deploy lên `https://vhoangkiet.github.io/vps-manager/`

## 3. Cài đặt trên VPS Ubuntu / Debian

```bash
curl -fsSL https://vhoangkiet.github.io/vps-manager/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/vps-manager.gpg
echo "deb [signed-by=/usr/share/keyrings/vps-manager.gpg] https://vhoangkiet.github.io/vps-manager stable main" | sudo tee /etc/apt/sources.list.d/vps-manager.list
sudo apt update && sudo apt install -y vps-manager
```

Cập nhật sau này giống mọi phần mềm Linux khác:

```bash
sudo apt update && sudo apt upgrade vps-manager
```
