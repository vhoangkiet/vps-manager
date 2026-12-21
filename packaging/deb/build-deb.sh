#!/usr/bin/env bash
# packaging/deb/build-deb.sh - Build vps-manager_<version>_all.deb

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="$(tr -d '[:space:]' < "${REPO_ROOT}/VERSION")"
OUT_DIR="${1:-${REPO_ROOT}/dist}"
PKG_NAME="vps-manager"
ARCH="all"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

PKG_DIR="${STAGE_DIR}/${PKG_NAME}_${VERSION}_${ARCH}"
mkdir -p "${PKG_DIR}/DEBIAN"
mkdir -p "${PKG_DIR}/opt/vps-manager"
mkdir -p "${PKG_DIR}/usr/local/bin"

# Copy runtime payload (exclude dev/CI/git/dist artifacts)
for item in bin config deploy docs lib modules templates LICENSE README.md VERSION manager.sh install.sh uninstall.sh; do
    cp -a "${REPO_ROOT}/${item}" "${PKG_DIR}/opt/vps-manager/"
done

chmod 0755 "${PKG_DIR}/opt/vps-manager/manager.sh" \
           "${PKG_DIR}/opt/vps-manager/bin/vps-manager" \
           "${PKG_DIR}/opt/vps-manager/install.sh" \
           "${PKG_DIR}/opt/vps-manager/uninstall.sh"

ln -sf "/opt/vps-manager/bin/vps-manager" "${PKG_DIR}/usr/local/bin/vps-manager"

cat > "${PKG_DIR}/DEBIAN/control" <<EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: admin
Priority: optional
Architecture: ${ARCH}
Depends: bash (>= 4.4), coreutils, curl, ca-certificates, git
Maintainer: vhoangkiet <https://github.com/vhoangkiet/vps-manager>
Homepage: https://github.com/vhoangkiet/vps-manager
Description: Automated VPS management and deployment CLI for Ubuntu and Debian
 Modular Bash CLI to manage Nginx, multi-version PHP-FPM, Composer,
 Node.js/PM2, PostgreSQL, Certbot SSL, Supervisor, Cron, Docker,
 and release-based deployments for Laravel, Next.js, Node.js, SPA, and Docker.
EOF

cat > "${PKG_DIR}/DEBIAN/postinst" <<'EOF'
#!/usr/bin/env bash
set -e

mkdir -p /etc/vps-manager \
         /var/lib/vps-manager/projects \
         /var/lib/vps-manager/history \
         /var/log/vps-manager \
         /var/backups/vps-manager \
         /var/lock/vps-manager

chmod 0750 /etc/vps-manager /var/lib/vps-manager /var/log/vps-manager
chmod 0700 /var/backups/vps-manager

if [ ! -f /etc/vps-manager/config.conf ] && [ -f /opt/vps-manager/config/defaults.conf ]; then
    cp /opt/vps-manager/config/defaults.conf /etc/vps-manager/config.conf
    chmod 0640 /etc/vps-manager/config.conf
fi

exit 0
EOF

cat > "${PKG_DIR}/DEBIAN/prerm" <<'EOF'
#!/usr/bin/env bash
set -e
# Never remove installed services, projects, databases, logs, or backups on package removal.
exit 0
EOF

chmod 0755 "${PKG_DIR}/DEBIAN/postinst" "${PKG_DIR}/DEBIAN/prerm"

mkdir -p "$OUT_DIR"
OUT_DEB="${OUT_DIR}/${PKG_NAME}_${VERSION}_${ARCH}.deb"
dpkg-deb --build --root-owner-group "$PKG_DIR" "$OUT_DEB"
(cd "$OUT_DIR" && sha256sum "$(basename "$OUT_DEB")" > "$(basename "$OUT_DEB").sha256")
printf 'Built: %s\n' "$OUT_DEB"
