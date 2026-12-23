#!/usr/bin/env bash
# tests/run_tests.sh - Standalone unit test runner (works without Bats installed)

set -u -o pipefail

VPSM_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export VPSM_ROOT

TEST_TMP="$(mktemp -d)"
trap 'rm -rf "$TEST_TMP"' EXIT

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

PASS=0
FAIL=0

assert_ok() {
    local desc="$1"; shift
    if "$@"; then
        PASS=$((PASS + 1))
        printf '  PASS: %s\n' "$desc"
    else
        FAIL=$((FAIL + 1))
        printf '  FAIL: %s (expected exit 0)\n' "$desc" >&2
    fi
}

assert_fail() {
    local desc="$1"; shift
    if "$@"; then
        FAIL=$((FAIL + 1))
        printf '  FAIL: %s (expected non-zero exit)\n' "$desc" >&2
    else
        PASS=$((PASS + 1))
        printf '  PASS: %s\n' "$desc"
    fi
}

assert_eq() {
    local desc="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        PASS=$((PASS + 1))
        printf '  PASS: %s\n' "$desc"
    else
        FAIL=$((FAIL + 1))
        printf '  FAIL: %s (expected=[%s] actual=[%s])\n' "$desc" "$expected" "$actual" >&2
    fi
}

printf 'Running VPS Manager CLI unit tests...\n'

# Validators
assert_ok   "valid domain example.com"            validate_domain "example.com"
assert_ok   "valid subdomain api.app.example.io"  validate_domain "api.app.example.io"
assert_fail "invalid domain underscore"           validate_domain "bad_domain.com"
assert_fail "invalid domain injection"            validate_domain "example.com;id"
assert_ok   "valid project name"                  validate_project_name "my-laravel_app1"
assert_ok   "valid project name with dot"         validate_project_name "hrm-dev.macusaone.com"
assert_ok   "valid project name uppercase"        validate_project_name "MyApp"
assert_fail "invalid project name traversal"      validate_project_name "app..evil"
assert_fail "invalid project name slash"          validate_project_name "app/evil"
assert_ok   "valid username"                      validate_username "app_demo"
assert_fail "reject reserved root username"       validate_username "root"
assert_ok   "valid port 80"                       validate_port "80"
assert_fail "reject port 70000"                   validate_port "70000"
assert_fail "reject privileged port 80"           validate_unprivileged_port "80"
assert_ok   "accept unprivileged port 3000"       validate_unprivileged_port "3000"
assert_ok   "accept safe path"                    validate_safe_path "/var/www/demo"
assert_fail "reject traversal path"               validate_safe_path "/var/www/../etc"
assert_fail "reject /etc root"                    validate_safe_path "/etc"
assert_fail "reject relative path"                validate_safe_path "var/www"
assert_ok   "accept php 8.3"                      validate_php_version "8.3"
assert_fail "reject php 5.6"                      validate_php_version "5.6"
assert_ok   "accept node 22"                      validate_node_major "22"
assert_ok   "accept pg 16"                        validate_pg_version "16"
assert_ok   "accept https git url"                validate_git_url "https://github.com/org/repo.git"
assert_ok   "accept ssh git url"                  validate_git_url "git@github.com:org/repo.git"
assert_fail "reject git url injection"            validate_git_url "https://github.com/org/repo.git;id"
assert_ok   "accept valid cron expr"              validate_cron_expression "0 2 * * *"
assert_ok   "accept @daily cron preset"           validate_cron_expression "@daily"
assert_fail "reject invalid cron expr"            validate_cron_expression "* * * *"
assert_ok   "accept valid CIDR"                   validate_cidr_or_ip "10.0.0.0/24"
assert_fail "reject invalid IP octet"             validate_cidr_or_ip "999.0.0.1"
assert_ok   "accept valid email"                  validate_email "admin@example.com"
assert_fail "reject invalid email"                validate_email "not-an-email"
assert_ok   "accept valid ssh-ed25519 pubkey"     validate_ssh_pubkey "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl user@host"
assert_fail "reject invalid ssh pubkey"           validate_ssh_pubkey "not-a-key"
assert_fail "reject ssh pubkey with newline"      validate_ssh_pubkey $'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\ncommand="id"'

# Metadata safety (no eval/source)
MFILE="${VPSM_DATA_DIR}/projects/demo.meta"
meta_set "$MFILE" "NAME" "demo"
meta_set "$MFILE" "DOMAIN" "demo.example.com"
meta_set "$MFILE" "EVIL" '$(echo PWNED)'
assert_eq "meta_get NAME"   "demo"             "$(meta_get "$MFILE" "NAME")"
assert_eq "meta_get DOMAIN" "demo.example.com" "$(meta_get "$MFILE" "DOMAIN")"
assert_eq "meta_get EVIL literal (no eval)" '$(echo PWNED)' "$(meta_get "$MFILE" "EVIL")"

# Secret redaction
REDACTED="$(vpsm_redact_secrets "PASSWORD=secret123 Bearer tok_abc https://u:pw@host/db")"
assert_fail "redact PASSWORD value" bash -c "[[ '$REDACTED' == *secret123* ]]"
assert_fail "redact Bearer token"   bash -c "[[ '$REDACTED' == *tok_abc* ]]"
assert_fail "redact URL password"   bash -c "[[ '$REDACTED' == *:pw@* ]]"

# OS detection fixture
OS_REL="${TEST_TMP}/os-release"
printf 'ID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=noble\nPRETTY_NAME="Ubuntu 24.04 LTS"\n' > "$OS_REL"
VPSM_OS_RELEASE_FILE="$OS_REL" vpsm_detect_os
assert_eq "detect OS_ID" "ubuntu" "$OS_ID"
assert_eq "detect OS_VERSION_CODENAME" "noble" "$OS_VERSION_CODENAME"
VPSM_OS_RELEASE_FILE="$OS_REL" assert_ok "Ubuntu 24.04 supported" vpsm_is_supported_os

# Template rendering
TPL_SRC="${TEST_TMP}/tpl.conf"
TPL_DST="${TEST_TMP}/out.conf"
printf 'server_name {{DOMAIN}};\nproxy_pass http://127.0.0.1:{{APP_PORT}};\n' > "$TPL_SRC"
vpsm_render_template "$TPL_SRC" "$TPL_DST" "DOMAIN=app.example.com" "APP_PORT=3000"
assert_ok "template DOMAIN rendered" grep -q "server_name app.example.com;" "$TPL_DST"
assert_ok "template APP_PORT rendered" grep -q "proxy_pass http://127.0.0.1:3000;" "$TPL_DST"

# Backup round-trip
ORIG="${TEST_TMP}/sample.conf"
printf 'hello=world\n' > "$ORIG"
BAK="$(backup_file "$ORIG" "unit")"
assert_ok "backup file created" test -f "$BAK"
printf 'corrupted=1\n' > "$ORIG"
backup_restore_file "$BAK" "$ORIG"
assert_ok "backup file restored" grep -q "hello=world" "$ORIG"

# CLI smoke checks (no root required)
assert_ok "cli --version" bash "${VPSM_ROOT}/manager.sh" --version
assert_ok "cli --help"    bash "${VPSM_ROOT}/manager.sh" --help
assert_ok "cli --dry-run nginx reload" bash "${VPSM_ROOT}/manager.sh" --dry-run --no-color nginx reload

printf '\nResults: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
