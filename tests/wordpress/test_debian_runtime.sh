#!/usr/bin/env bash
# ==============================================================================
# Inception WordPress Service: In-Container Acceptance Test Suite
#
# Execution Context:
# This script is strictly an IN-CONTAINER acceptance test suite.
# It verifies the running container state, processes, and service integration.
#
# To execute safely from the host without manual shell attachment:
#   docker compose exec -T wordpress /path/to/test_debian_runtime.sh
# Or invoke via the host wrapper:
#   tests/wordpress/test_debian_runtime.sh --host
# ==============================================================================

set -euo pipefail

# ------------------------------------------------------------------------------
# Host Invocation Wrapper
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "--host" ]]; then
    echo "======================================================================"
    echo "WordPress Acceptance Test: Host Wrapper Dispatch"
    echo "======================================================================"
    if ! command -v docker >/dev/null 2>&1; then
        echo "[ERROR] Docker CLI not found on host." >&2
        exit 1
    fi
    if ! docker info >/dev/null 2>&1; then
        echo "[ERROR] Docker daemon unreachable. Ensure Docker service is running." >&2
        exit 1
    fi
    container_id=$(docker ps -q -f "name=wordpress" | head -n 1)
    if [[ -z "$container_id" ]]; then
        echo "[ERROR] No running WordPress container found." >&2
        echo "        Please start containers before running acceptance tests: docker compose up -d" >&2
        exit 1
    fi
    echo "[INFO] Running acceptance suite inside container '$container_id' via stream dispatch..."
    docker exec -i "$container_id" env IN_CONTAINER_ACCEPTANCE=1 /bin/bash < "$0"
    exit $?
fi

# ------------------------------------------------------------------------------
# Strict Execution Context Validation (Reject Non-Container Environments)
# ------------------------------------------------------------------------------
env_invalid=0
env_reason=""

if [[ "${IN_CONTAINER_ACCEPTANCE:-0}" != "1" ]]; then
    if ! command -v php >/dev/null 2>&1; then
        env_invalid=1
        env_reason="PHP binary is missing from PATH"
    elif ! command -v wp >/dev/null 2>&1; then
        env_invalid=1
        env_reason="WP-CLI binary is missing from PATH"
    elif [[ ! -d "/var/www/html" ]]; then
        env_invalid=1
        env_reason="Container web root /var/www/html does not exist"
    elif ! grep -q "php-fpm" /proc/1/cmdline 2>/dev/null; then
        env_invalid=1
        env_reason="PID 1 is not PHP-FPM (found '$(cat /proc/1/cmdline 2>/dev/null | tr '\0' ' ' || echo "unknown")')"
    fi
else
    # Inside streamed container execution, verify required container paths and binaries
    if ! command -v php >/dev/null 2>&1 || ! command -v wp >/dev/null 2>&1 || [[ ! -d "/var/www/html" ]]; then
        env_invalid=1
        env_reason="Container environment missing required PHP/WP-CLI binaries or /var/www/html"
    fi
fi

if [[ "$env_invalid" -eq 1 ]]; then
    echo "======================================================================" >&2
    echo "[ERROR] Invalid execution environment for test_debian_runtime.sh" >&2
    echo "======================================================================" >&2
    echo "This script is strictly an IN-CONTAINER acceptance test suite." >&2
    echo "Detected invalid environment: $env_reason" >&2
    echo "" >&2
    echo "To run this suite safely from the host against the active container, use:" >&2
    echo "  docker compose exec -T wordpress /path/to/tests/wordpress/test_debian_runtime.sh" >&2
    echo "Or run via the host wrapper flag:" >&2
    echo "  $0 --host" >&2
    echo "======================================================================" >&2
    exit 2
fi

PASSED_COUNT=0
FAILED_COUNT=0

log_pass() {
    echo "  [PASS] $1"
    PASSED_COUNT=$((PASSED_COUNT + 1))
}

log_fail() {
    echo "  [FAIL] $1" >&2
    FAILED_COUNT=$((FAILED_COUNT + 1))
}

echo "======================================================================"
echo "WordPress In-Container Runtime Integration Acceptance Suite"
echo "======================================================================"

# 1. Verify PHP 8.2 version
PHP_VER=$(php -v | head -n 1 || true)
if echo "$PHP_VER" | grep -q "PHP 8.2"; then
    log_pass "PHP version is 8.2 ($PHP_VER)"
else
    log_fail "PHP version is not 8.2 ($PHP_VER)"
fi

# 2. Verify essential PHP extensions
for ext in mysqli pdo_mysql curl gd intl mbstring xml zip bcmath imagick; do
    if php -m | grep -qi "^${ext}$"; then
        log_pass "PHP extension '$ext' loaded"
    else
        log_fail "PHP extension '$ext' missing"
    fi
done

# 3. Verify WP-CLI version
if command -v wp >/dev/null 2>&1; then
    WP_CLI_VER=$(wp --version --allow-root 2>/dev/null || true)
    if echo "$WP_CLI_VER" | grep -q "WP-CLI 2.12.0"; then
        log_pass "WP-CLI version 2.12.0 verified ($WP_CLI_VER)"
    else
        log_fail "WP-CLI version mismatch ($WP_CLI_VER)"
    fi
else
    log_fail "wp command not found in PATH"
fi

# 4. Verify FastCGI listener on port 9000
if command -v ss >/dev/null 2>&1; then
    if ss -tlpn | grep -q ":9000"; then
        log_pass "PHP-FPM listening on TCP port 9000 (verified via ss)"
    else
        log_fail "No process listening on TCP port 9000 (verified via ss)"
    fi
elif command -v netstat >/dev/null 2>&1; then
    if netstat -tlpn | grep -q ":9000"; then
        log_pass "PHP-FPM listening on TCP port 9000 (verified via netstat)"
    else
        log_fail "No process listening on TCP port 9000 (verified via netstat)"
    fi
elif timeout 1 bash -c 'cat < /dev/null > /dev/tcp/127.0.0.1/9000' 2>/dev/null; then
    log_pass "PHP-FPM listening on TCP port 9000 (verified via bash /dev/tcp)"
else
    log_fail "TCP port 9000 unreachable via bash /dev/tcp connection"
fi

# 5. Verify WordPress installation status via WP-CLI
if wp core is-installed --path=/var/www/html --allow-root >/dev/null 2>&1; then
    log_pass "WordPress core is reported as installed"
else
    log_fail "WordPress core is not installed according to WP-CLI"
fi

# 6. Verify WordPress core version
WP_CORE_VER=$(wp core version --path=/var/www/html --allow-root 2>/dev/null || true)
if [[ "$WP_CORE_VER" == "7.1.4" ]]; then
    log_pass "WordPress core version is 7.1.4"
else
    log_fail "WordPress core version mismatch ($WP_CORE_VER)"
fi

# 7. Verify Administrator account (operator)
if wp user get operator --field=roles --path=/var/www/html --allow-root 2>/dev/null | grep -q "administrator"; then
    log_pass "Administrator account 'operator' exists with role 'administrator'"
else
    log_fail "Administrator account 'operator' missing or role mismatch"
fi

# 8. Verify Secondary account (paalexan)
if wp user get paalexan --field=roles --path=/var/www/html --allow-root 2>/dev/null | grep -q "subscriber"; then
    log_pass "Secondary user 'paalexan' exists with role 'subscriber'"
else
    log_fail "Secondary user 'paalexan' missing or role mismatch"
fi

# 9. Fail-closed capability inspection for secondary user (paalexan)
user_err=$(mktemp)
if ! user_roles=$(wp user get paalexan --field=roles --path=/var/www/html --allow-root 2>"$user_err"); then
    err_msg=$(cat "$user_err" 2>/dev/null | tr '\n' ' ' || echo "User lookup failed")
    log_fail "Failed to query secondary user 'paalexan': $err_msg"
elif [[ -z "${user_roles//[[:space:]]/}" ]]; then
    log_fail "Failed to verify secondary user role: WP-CLI returned empty role output for 'paalexan'"
elif ! echo "$user_roles" | grep -qw "subscriber"; then
    log_fail "Secondary user 'paalexan' role mismatch: expected 'subscriber', got '$user_roles'"
else
    caps_err=$(mktemp)
    if ! caps=$(wp user list-caps paalexan --path=/var/www/html --allow-root 2>"$caps_err"); then
        err_msg=$(cat "$caps_err" 2>/dev/null | tr '\n' ' ' || echo "Capability lookup command failed")
        log_fail "Capability inspection command failed for 'paalexan': $err_msg"
    elif [[ -z "${caps//[[:space:]]/}" ]]; then
        log_fail "Capability inspection failed: WP-CLI returned empty capability output for 'paalexan'"
    elif ! echo "$caps" | grep -qw "read"; then
        log_fail "Capability inspection failed: expected subscriber capability 'read' was missing"
    else
        forbidden_found=()
        for forbidden_cap in manage_options edit_others_posts delete_others_posts edit_theme_options activate_plugins edit_users; do
            if echo "$caps" | grep -qw "$forbidden_cap"; then
                forbidden_found+=("$forbidden_cap")
            fi
        done
        if [[ ${#forbidden_found[@]} -gt 0 ]]; then
            log_fail "Privilege boundary violation: Subscriber account has administrator capabilities: ${forbidden_found[*]}"
        else
            log_pass "Subscriber privilege boundary intact: role verified as 'subscriber', 'read' capability confirmed, administrative capabilities absent"
        fi
    fi
    rm -f "$caps_err"
fi
rm -f "$user_err"

# 10. Verify unprivileged www-data worker database access via wp-config.php without leaking credentials
db_test_err=$(mktemp)
if su -s /bin/bash www-data -c 'php -r "
    try {
        require \"/var/www/html/wp-config.php\";
        \$mysqli = @new mysqli(DB_HOST, DB_USER, DB_PASSWORD, DB_NAME);
        if (\$mysqli->connect_errno) {
            exit(1);
        }
        exit(0);
    } catch (Throwable \$e) {
        exit(1);
    }
"' 2>"$db_test_err"; then
    log_pass "Unprivileged worker user 'www-data' successfully connects to database using wp-config.php"
else
    log_fail "Unprivileged worker user 'www-data' failed database connection check"
fi
rm -f "$db_test_err"

# 11. Verify filesystem ownership and permissions
OWNER=$(stat -c "%U:%G" /var/www/html || true)
if [[ "$OWNER" == "www-data:www-data" ]]; then
    log_pass "Volume /var/www/html is owned by www-data:www-data"
else
    log_fail "Volume ownership mismatch ($OWNER)"
fi

CFG_PERM=$(stat -c "%a" /var/www/html/wp-config.php 2>/dev/null || true)
if [[ "$CFG_PERM" == "640" || "$CFG_PERM" == "600" ]]; then
    log_pass "wp-config.php has secure permissions ($CFG_PERM)"
else
    log_fail "wp-config.php permissions too permissive or incorrect ($CFG_PERM)"
fi

# 12. Verify runtime secret directory security boundary and tmpfs backing
RUNTIME_SEC_DIR="${WORDPRESS_RUNTIME_SECRET_DIR:-/run/secrets/runtime}"
if [[ ! -d "$RUNTIME_SEC_DIR" && -d "/run/php/secrets" ]]; then
    RUNTIME_SEC_DIR="/run/php/secrets"
fi

if [[ -d "$RUNTIME_SEC_DIR" ]]; then
    sec_dir_owner=$(stat -c "%U:%G" "$RUNTIME_SEC_DIR" 2>/dev/null || true)
    sec_dir_mode=$(stat -c "%a" "$RUNTIME_SEC_DIR" 2>/dev/null || true)
    if [[ "$sec_dir_owner" == "www-data:www-data" && "$sec_dir_mode" == "700" ]]; then
        log_pass "Runtime secret directory has secure ownership and mode ($sec_dir_owner, $sec_dir_mode)"
    else
        log_fail "Runtime secret directory permissions insecure: owner=$sec_dir_owner, mode=$sec_dir_mode"
    fi

    sec_fs=$(stat -f -c %T "$RUNTIME_SEC_DIR" 2>/dev/null || true)
    if [[ "$sec_fs" == "tmpfs" || "$sec_fs" == "ramfs" ]]; then
        log_pass "Runtime secret directory is verified memory-backed ($sec_fs)"
    else
        log_fail "Runtime secret directory is on non-memory filesystem ($sec_fs)"
    fi

    runtime_secret_file="${RUNTIME_SEC_DIR}/db_password"
    if [[ -f "$runtime_secret_file" ]]; then
        sec_file_owner=$(stat -c "%U:%G" "$runtime_secret_file" 2>/dev/null || true)
        sec_file_mode=$(stat -c "%a" "$runtime_secret_file" 2>/dev/null || true)
        if [[ "$sec_file_owner" == "www-data:www-data" && "$sec_file_mode" == "400" ]]; then
            log_pass "Runtime secret file has secure mode 0400 and www-data ownership"
        else
            log_fail "Runtime secret file permissions insecure: owner=$sec_file_owner, mode=$sec_file_mode"
        fi
    fi
fi

# 13. Verify dynamic secret resolution (no plaintext secret in wp-config.php, zero argument leakage)
if [[ -f "/var/www/html/wp-config.php" ]]; then
    if grep -q "file_get_contents" /var/www/html/wp-config.php; then
        log_pass "wp-config.php uses dynamic secret resolution"
    else
        log_fail "wp-config.php does not use dynamic secret resolution"
    fi

    # Check for raw password string in wp-config.php using file pattern (zero process argument leakage)
    if [[ -r "/run/secrets/db_password" ]]; then
        if grep -qFf /run/secrets/db_password /var/www/html/wp-config.php; then
            log_fail "SECURITY DEFECT: Raw database password stored in plaintext inside wp-config.php"
        else
            log_pass "No plaintext database password found in wp-config.php (zero argument leakage)"
        fi
    fi
fi

# 14. Verify PID 1 process
PID1_CMD=$(cat /proc/1/cmdline 2>/dev/null | tr '\0' ' ' || true)
if echo "$PID1_CMD" | grep -q "php-fpm"; then
    log_pass "PID 1 is PHP-FPM ($PID1_CMD)"
else
    log_fail "PID 1 is not PHP-FPM ($PID1_CMD)"
fi

echo "======================================================================"
echo "Runtime Integration Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ "${FAILED_COUNT}" -gt 0 ]]; then
    exit 1
fi
exit 0
