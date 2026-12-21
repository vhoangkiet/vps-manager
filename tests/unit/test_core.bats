#!/usr/bin/env bats
# tests/unit/test_core.bats - Bats unit tests for VPS Manager CLI core libraries

setup() {
  export VPSM_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  export TEST_TMP="$(mktemp -d)"
  export VPSM_DATA_DIR="${TEST_TMP}/data"
  export VPSM_LOG_DIR="${TEST_TMP}/logs"
  export VPSM_BACKUP_DIR="${TEST_TMP}/backups"
  export VPSM_LOCK_DIR="${TEST_TMP}/locks"
  export NO_COLOR=1
  mkdir -p "$VPSM_DATA_DIR" "$VPSM_LOG_DIR" "$VPSM_BACKUP_DIR" "$VPSM_LOCK_DIR"

  source "${VPSM_ROOT}/lib/common.sh"
  source "${VPSM_ROOT}/lib/logger.sh"
  source "${VPSM_ROOT}/lib/validator.sh"
  source "${VPSM_ROOT}/lib/filesystem.sh"
  source "${VPSM_ROOT}/lib/metadata.sh"
  source "${VPSM_ROOT}/lib/backup.sh"
}

teardown() {
  rm -rf "$TEST_TMP"
}

@test "validate_domain accepts valid domains and rejects invalid ones" {
  run validate_domain "example.com"
  [ "$status" -eq 0 ]
  run validate_domain "api.staging.example.co.uk"
  [ "$status" -eq 0 ]
  run validate_domain "not_a_domain"
  [ "$status" -ne 0 ]
  run validate_domain "-bad.example.com"
  [ "$status" -ne 0 ]
  run validate_domain "example.com;rm -rf /"
  [ "$status" -ne 0 ]
}

@test "validate_port and validate_unprivileged_port" {
  run validate_port "80"
  [ "$status" -eq 0 ]
  run validate_port "65536"
  [ "$status" -ne 0 ]
  run validate_unprivileged_port "80"
  [ "$status" -ne 0 ]
  run validate_unprivileged_port "3000"
  [ "$status" -eq 0 ]
}

@test "validate_safe_path blocks traversal and system roots" {
  run validate_safe_path "/var/www/myapp"
  [ "$status" -eq 0 ]
  run validate_safe_path "/var/www/../etc/passwd"
  [ "$status" -ne 0 ]
  run validate_safe_path "/"
  [ "$status" -ne 0 ]
  run validate_safe_path "/etc"
  [ "$status" -ne 0 ]
  run validate_safe_path "relative/path"
  [ "$status" -ne 0 ]
}

@test "validate_cron_expression supports presets and 5-field syntax" {
  run validate_cron_expression "0 2 * * *"
  [ "$status" -eq 0 ]
  run validate_cron_expression "@daily"
  [ "$status" -eq 0 ]
  run validate_cron_expression "invalid cron"
  [ "$status" -ne 0 ]
}

@test "validate_git_url rejects shell metacharacters" {
  run validate_git_url "https://github.com/org/repo.git"
  [ "$status" -eq 0 ]
  run validate_git_url "git@github.com:org/repo.git"
  [ "$status" -eq 0 ]
  run validate_git_url "https://github.com/org/repo.git;id"
  [ "$status" -ne 0 ]
}

@test "metadata store writes and reads safely without eval" {
  local mfile="${VPSM_DATA_DIR}/projects/demo.meta"
  meta_set "$mfile" "NAME" "demo"
  meta_set "$mfile" "DOMAIN" "demo.example.com"
  meta_set "$mfile" "EVIL" "\$(echo PWNED)"
  [ "$(meta_get "$mfile" "NAME")" = "demo" ]
  [ "$(meta_get "$mfile" "DOMAIN")" = "demo.example.com" ]
  [ "$(meta_get "$mfile" "EVIL")" = "\$(echo PWNED)" ]
}

@test "logger redacts passwords and tokens" {
  local out
  out="$(vpsm_redact_secrets "DB_PASSWORD=supersecret Bearer abc123.xyz https://user:pass@host/db")"
  [[ "$out" != *"supersecret"* ]]
  [[ "$out" != *"abc123.xyz"* ]]
  [[ "$out" != *":pass@"* ]]
  [[ "$out" == *"[REDACTED]"* ]]
}

@test "vpsm_detect_os reads custom os-release fixture" {
  local rel="${TEST_TMP}/os-release"
  cat > "$rel" <<EOF
ID=ubuntu
VERSION_ID="24.04"
VERSION_CODENAME=noble
PRETTY_NAME="Ubuntu 24.04.1 LTS"
EOF
  VPSM_OS_RELEASE_FILE="$rel" vpsm_detect_os
  [ "$OS_ID" = "ubuntu" ]
  [ "$OS_VERSION_ID" = "24.04" ]
  [ "$OS_VERSION_CODENAME" = "noble" ]
}

@test "template rendering replaces placeholders safely" {
  local src="${TEST_TMP}/tpl.conf"
  local dst="${TEST_TMP}/out.conf"
  printf 'server_name {{DOMAIN}};\nproxy_pass http://127.0.0.1:{{APP_PORT}};\n' > "$src"
  vpsm_render_template "$src" "$dst" "DOMAIN=app.example.com" "APP_PORT=3000"
  grep -q "server_name app.example.com;" "$dst"
  grep -q "proxy_pass http://127.0.0.1:3000;" "$dst"
}
