#!/usr/bin/env bash
# packaging/apt/build-repo.sh - Build static APT repository for GitHub Pages

set -euo pipefail

DEB_DIR="${1:-dist}"
SITE_DIR="${2:-apt-repo}"
DIST="stable"
COMPONENT="main"
ARCH="all"

mkdir -p "${SITE_DIR}/pool/${COMPONENT}"
mkdir -p "${SITE_DIR}/dists/${DIST}/${COMPONENT}/binary-${ARCH}"
mkdir -p "${SITE_DIR}/dists/${DIST}/${COMPONENT}/binary-amd64"
mkdir -p "${SITE_DIR}/dists/${DIST}/${COMPONENT}/binary-arm64"

cp -f "${DEB_DIR}"/*.deb "${SITE_DIR}/pool/${COMPONENT}/"

(
    cd "${SITE_DIR}"
    dpkg-scanpackages --multiversion "pool/${COMPONENT}" > "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages"
    gzip -9c "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages" > "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages.gz"

    # Mirror index for amd64 & arm64 so standard APT clients resolve Arch: all cleanly
    cp "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages" "dists/${DIST}/${COMPONENT}/binary-amd64/Packages"
    cp "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages.gz" "dists/${DIST}/${COMPONENT}/binary-amd64/Packages.gz"
    cp "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages" "dists/${DIST}/${COMPONENT}/binary-arm64/Packages"
    cp "dists/${DIST}/${COMPONENT}/binary-${ARCH}/Packages.gz" "dists/${DIST}/${COMPONENT}/binary-arm64/Packages.gz"

    cat > "dists/${DIST}/Release" <<EOF
Origin: VPS Manager CLI
Label: vps-manager
Suite: ${DIST}
Codename: ${DIST}
Architectures: all amd64 arm64
Components: ${COMPONENT}
Description: Official APT repository for VPS Manager CLI
Date: $(LC_ALL=C date -Ru)
EOF

    apt-ftparchive release "dists/${DIST}" >> "dists/${DIST}/Release"

    # Optional GPG signing when APT_GPG_KEY_ID is set in CI
    if [[ -n "${APT_GPG_KEY_ID:-}" ]]; then
        gpg --batch --yes -u "${APT_GPG_KEY_ID}" --armor --output "dists/${DIST}/Release.gpg" --detach-sign "dists/${DIST}/Release"
        gpg --batch --yes -u "${APT_GPG_KEY_ID}" --armor --output "dists/${DIST}/InRelease" --clearsign "dists/${DIST}/Release"
        gpg --batch --yes --armor --export "${APT_GPG_KEY_ID}" > "gpg.key"
    fi
)

# Simple landing page for GitHub Pages
cat > "${SITE_DIR}/index.html" <<'EOF'
<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>VPS Manager CLI APT Repository</title></head>
<body style="font-family:system-ui,sans-serif;max-width:720px;margin:3rem auto;padding:0 1rem;line-height:1.6">
  <h1>VPS Manager CLI — APT Repository</h1>
  <p>Install on Ubuntu / Debian:</p>
  <pre style="background:#111;color:#eee;padding:1rem;border-radius:6px;overflow:auto">curl -fsSL https://vhoangkiet.github.io/vps-manager/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/vps-manager.gpg
echo "deb [signed-by=/usr/share/keyrings/vps-manager.gpg] https://vhoangkiet.github.io/vps-manager stable main" | sudo tee /etc/apt/sources.list.d/vps-manager.list
sudo apt update &amp;&amp; sudo apt install -y vps-manager</pre>
</body>
</html>
EOF

touch "${SITE_DIR}/.nojekyll"
printf 'APT repository generated in: %s\n' "$SITE_DIR"
