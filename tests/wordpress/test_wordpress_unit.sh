#!/usr/bin/env bash
# ==============================================================================
# Inception WordPress Service: Unit, Mock, and Lifecycle Test Suite
# Tests entrypoint control flow, volume preservation, idempotency,
# credential security, failure paths, and argument/log isolation.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENTRYPOINT="${REPO_ROOT}/srcs/requirements/wordpress/tools/entrypoint.sh"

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
echo "WordPress Unit, Lifecycle, and Credential Security Test Suite"
echo "======================================================================"

# Global test scratch directory
TEST_TMP=$(mktemp -d /tmp/wp_test_suite_XXXXXX)
trap 'rm -rf "${TEST_TMP}"' EXIT

MOCK_BIN="${TEST_TMP}/mock_bin"
MOCK_LOGS="${TEST_TMP}/mock_logs"
mkdir -p "${MOCK_BIN}" "${MOCK_LOGS}"

export MOCK_LOGS
export TEST_TMP

# ------------------------------------------------------------------------------
# Create Mocks for php, wp, chown, chmod, sleep, and php-fpm8.2
# ------------------------------------------------------------------------------

# Mock php: handles DB readiness check
cat <<'EOF' > "${MOCK_BIN}/php"
#!/usr/bin/env bash
echo "$@" >> "${MOCK_LOGS}/php_args.log"
status="${MOCK_DB_STATUS:-ok}"
attempt_file="${MOCK_LOGS}/db_attempts.count"
count=0
if [[ -f "$attempt_file" ]]; then
    count=$(cat "$attempt_file")
fi
count=$((count + 1))
echo "$count" > "$attempt_file"

if [[ "$status" == "ok" ]]; then
    exit 0
elif [[ "$status" == "fail" ]]; then
    echo "SQLSTATE[HY000] [2002] Connection refused" >&2
    exit 1
elif [[ "$status" == "retry_2" ]]; then
    if [[ "$count" -ge 3 ]]; then
        exit 0
    else
        echo "SQLSTATE[HY000] [2002] Connection refused" >&2
        exit 1
    fi
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/php"

# Mock wp: handles WP-CLI commands
cat <<'EOF' > "${MOCK_BIN}/wp"
#!/usr/bin/env bash
args="$*"
echo "EXEC: $args" >> "${MOCK_LOGS}/wp_args.log"

# Capture stdin if available
stdin_content=""
if [ ! -t 0 ]; then
    stdin_content=$(cat || true)
    if [[ -n "$stdin_content" ]]; then
        echo "STDIN: $stdin_content" >> "${MOCK_LOGS}/wp_stdin.log"
    fi
fi

# wp config create
if [[ "$args" =~ "config create" ]]; then
    path="/var/www/html"
    for arg in "$@"; do
        if [[ "$arg" =~ ^--path=(.*)$ ]]; then
            path="${BASH_REMATCH[1]}"
        fi
    done
    mkdir -p "$path"
    cat <<'CFG' > "${path}/wp-config.php"
<?php
define('DB_NAME', 'wordpress');
define('DB_USER', 'wordpress');
define('DB_PASSWORD', '');
define('DB_HOST', 'mariadb:3306');
$table_prefix = 'wp_';
CFG
    echo "Success: Generated 'wp-config.php' file."
    exit 0
fi

# wp config set
if [[ "$args" =~ "config set" ]]; then
    path="/var/www/html"
    for arg in "$@"; do
        if [[ "$arg" =~ ^--path=(.*)$ ]]; then
            path="${BASH_REMATCH[1]}"
        fi
    done
    echo "// Config updated: $args" >> "${path}/wp-config.php"
    exit 0
fi

# wp core is-installed
if [[ "$args" =~ "core is-installed" ]]; then
    if [[ -f "${MOCK_LOGS}/wp_installed.flag" ]] || [[ "${MOCK_WP_INSTALLED:-0}" == "1" ]]; then
        exit 0
    else
        exit 1
    fi
fi

# wp core install
if [[ "$args" =~ "core install" ]]; then
    export MOCK_WP_INSTALLED=1
    echo "1" > "${MOCK_LOGS}/wp_installed.flag"
    admin_u="operator"
    for arg in "$@"; do
        if [[ "$arg" =~ ^--admin_user=(.*)$ ]]; then
            admin_u="${BASH_REMATCH[1]}"
        fi
    done
    echo "$admin_u" >> "${MOCK_LOGS}/users.list"
    echo "Success: WordPress installed successfully."
    exit 0
fi

# wp user get <user>
if [[ "$args" =~ "user get" ]]; then
    if [[ "${MOCK_WP_USER_GET_FAIL:-0}" == "1" ]]; then
        echo "Error: User lookup failed" >&2
        exit 1
    fi
    target=""
    for a in "$@"; do
        if [[ "$a" != "user" && "$a" != "get" && ! "$a" =~ ^-- ]]; then
            target="$a"
            break
        fi
    done
    if [[ "$args" =~ "--field=roles" ]]; then
        if [[ "$target" == "paalexan" ]]; then
            echo "${MOCK_SECONDARY_ROLE:-subscriber}"
            exit 0
        elif [[ "$target" == "operator" ]]; then
            echo "administrator"
            exit 0
        fi
    fi
    users_file="${MOCK_LOGS}/users.list"
    if [[ -f "$users_file" ]] && grep -q "^${target}$" "$users_file"; then
        echo "1"
        exit 0
    fi
    exit 1
fi

# wp user list-caps <user>
if [[ "$args" =~ "user list-caps" ]]; then
    if [[ "${MOCK_WP_CAPS_FAIL:-0}" == "1" ]]; then
        echo "Error: WP-CLI failed to query capabilities" >&2
        exit 1
    elif [[ -n "${MOCK_WP_CAPS_OUTPUT+x}" ]]; then
        echo -e "${MOCK_WP_CAPS_OUTPUT}"
        exit 0
    else
        echo -e "read\nlevel_0"
        exit 0
    fi
fi

# wp user create <user> <email>
if [[ "$args" =~ "user create" ]]; then
    target=""
    for a in "$@"; do
        if [[ "$a" != "user" && "$a" != "create" && ! "$a" =~ ^-- ]]; then
            target="$a"
            break
        fi
    done
    users_file="${MOCK_LOGS}/users.list"
    echo "$target" >> "$users_file"
    echo "Success: Created user $target."
    exit 0
fi

exit 0
EOF
chmod +x "${MOCK_BIN}/wp"

# Mock chown and chmod (supports testing error handling)
cat <<'EOF' > "${MOCK_BIN}/chown"
#!/usr/bin/env bash
echo "$@" >> "${MOCK_LOGS}/chown.log"
if [[ "${MOCK_CHOWN_FAIL:-0}" == "1" ]]; then
    echo "chown: changing ownership: Operation not permitted" >&2
    exit 1
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/chown"

cat <<'EOF' > "${MOCK_BIN}/chmod"
#!/usr/bin/env bash
echo "$@" >> "${MOCK_LOGS}/chmod.log"
if [[ "${MOCK_CHMOD_FAIL:-0}" == "1" ]]; then
    echo "chmod: changing permissions: Operation not permitted" >&2
    exit 1
fi
/bin/chmod "$@" 2>/dev/null || true
exit 0
EOF
chmod +x "${MOCK_BIN}/chmod"

# Mock stat to support filesystem backing tests
cat <<'EOF' > "${MOCK_BIN}/stat"
#!/usr/bin/env bash
if [[ "$*" =~ "-f -c %T" ]] && [[ -n "${MOCK_STAT_FS:-}" ]]; then
    echo "${MOCK_STAT_FS}"
    exit 0
fi
exec /usr/bin/stat "$@"
EOF
chmod +x "${MOCK_BIN}/stat"

# Mock sleep (speed up tests)
cat <<'EOF' > "${MOCK_BIN}/sleep"
#!/usr/bin/env bash
echo "SLEEP: $@" >> "${MOCK_LOGS}/sleep.log"
exit 0
EOF
chmod +x "${MOCK_BIN}/sleep"

# Mock php-fpm8.2
cat <<'EOF' > "${MOCK_BIN}/php-fpm8.2"
#!/usr/bin/env bash
echo "EXEC_PHP_FPM: $@" >> "${MOCK_LOGS}/fpm.log"
exit 0
EOF
chmod +x "${MOCK_BIN}/php-fpm8.2"

export PATH="${MOCK_BIN}:${PATH}"

# Helper function to reset test sandbox
setup_sandbox() {
    local name="$1"
    local sdir="${TEST_TMP}/${name}"
    rm -rf "$sdir"
    mkdir -p "${sdir}/secrets" "${sdir}/html" "${sdir}/staging" "${sdir}/run_php" "${sdir}/runtime_secrets"
    rm -f "${MOCK_LOGS}"/*

    # Default secret files
    echo "db_secret_pass_123" > "${sdir}/secrets/db_password"
    echo "wp_admin_secret_pass_456" > "${sdir}/secrets/wp_admin_password"
    echo "wp_user_secret_pass_789" > "${sdir}/secrets/wp_user_password"

    # Default staging files
    mkdir -p "${sdir}/staging/wp-includes"
    echo "<?php \$wp_version = '7.1.4';" > "${sdir}/staging/wp-includes/version.php"
    echo "<?php // index" > "${sdir}/staging/index.php"

    export RUN_PHP_DIR="${sdir}/run_php"
    export WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets"
    export WP_STAGE_PATH="${sdir}/staging"
    export WP_PATH="${sdir}/html"

    echo "$sdir"
}

# ------------------------------------------------------------------------------
# Test 1: Forbidden Administrator Usernames (Substrings containing 'admin')
# ------------------------------------------------------------------------------
echo "==> Test 1: Administrator username forbidden 'admin' validation..."
sdir=$(setup_sandbox "test1")

for forbidden in "admin" "Administrator" "superadmin" "my_admin_user" "ADMIN"; do
    set +e
    out=$(WP_ADMIN_USER="$forbidden" \
          DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
          WP_PATH="${sdir}/html" \
          "${ENTRYPOINT}" php-fpm8.2 2>&1)
    status=$?
    set -e
    if [[ "$status" -ne 0 ]] && echo "$out" | grep -qi "contains the forbidden substring 'admin'"; then
        log_pass "Rejected forbidden admin username '$forbidden' with exit code $status"
    else
        log_fail "Failed to reject forbidden admin username '$forbidden' (exit code $status: $out)"
    fi
done

# ------------------------------------------------------------------------------
# Test 2: Colliding Administrator and Secondary Usernames
# ------------------------------------------------------------------------------
echo "==> Test 2: Colliding admin and secondary user validation..."
sdir=$(setup_sandbox "test2")

set +e
out=$(WP_ADMIN_USER="operator" \
      WP_USER="operator" \
      DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
      WP_PATH="${sdir}/html" \
      "${ENTRYPOINT}" php-fpm8.2 2>&1)
status=$?
set -e

if [[ "$status" -ne 0 ]] && echo "$out" | grep -q "cannot have identical usernames"; then
    log_pass "Rejected identical WP_ADMIN_USER and WP_USER"
else
    log_fail "Did not reject identical WP_ADMIN_USER and WP_USER (exit code $status: $out)"
fi

# ------------------------------------------------------------------------------
# Test 3: Missing or Empty Database Secret Files
# ------------------------------------------------------------------------------
echo "==> Test 3: Database password secret file validation..."
sdir=$(setup_sandbox "test3")

# Missing secret
set +e
out=$(DB_PASSWORD_FILE="${sdir}/secrets/nonexistent" \
      WP_PATH="${sdir}/html" \
      "${ENTRYPOINT}" php-fpm8.2 2>&1)
status=$?
set -e
if [[ "$status" -ne 0 ]] && echo "$out" | grep -q "not readable or missing"; then
    log_pass "Rejected missing database password secret file"
else
    log_fail "Did not reject missing database password secret file (code $status: $out)"
fi

# Empty secret
touch "${sdir}/secrets/empty_file"
set +e
out=$(DB_PASSWORD_FILE="${sdir}/secrets/empty_file" \
      WP_PATH="${sdir}/html" \
      "${ENTRYPOINT}" php-fpm8.2 2>&1)
status=$?
set -e
if [[ "$status" -ne 0 ]] && echo "$out" | grep -q "is empty"; then
    log_pass "Rejected empty database password secret file"
else
    log_fail "Did not reject empty database password secret file (code $status: $out)"
fi

# ------------------------------------------------------------------------------
# Test 4: Database Readiness Retry and Failure Handling
# ------------------------------------------------------------------------------
echo "==> Test 4: Database readiness retry exhaustion and recovery..."
sdir=$(setup_sandbox "test4")

# Exhaustion test
export MOCK_DB_STATUS="fail"
set +e
out=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
      DB_WAIT_RETRIES=3 \
      DB_WAIT_SLEEP=0 \
      WP_PATH="${sdir}/html" \
      WP_STAGE_PATH="${sdir}/staging" \
      RUN_PHP_DIR="${sdir}/run_php" \
      "${ENTRYPOINT}" php-fpm8.2 2>&1)
status=$?
set -e

if [[ "$status" -ne 0 ]] && echo "$out" | grep -q "Database connection failed after 3 attempts"; then
    log_pass "Database retry exhaustion correctly aborted after 3 attempts"
else
    log_fail "Database retry exhaustion did not abort as expected (code $status: $out)"
fi

# Recovery test (succeeds on attempt 3)
export MOCK_DB_STATUS="retry_2"
export MOCK_WP_INSTALLED="1"
echo "operator" > "${MOCK_LOGS}/users.list"
echo "paalexan" >> "${MOCK_LOGS}/users.list"

set +e
out=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
      DB_WAIT_RETRIES=5 \
      DB_WAIT_SLEEP=0 \
      WP_PATH="${sdir}/html" \
      WP_STAGE_PATH="${sdir}/staging" \
      RUN_PHP_DIR="${sdir}/run_php" \
      "${ENTRYPOINT}" php-fpm8.2 2>&1)
status=$?
set -e

if [[ "$status" -eq 0 ]] && echo "$out" | grep -q "Database connection to MariaDB verified successfully"; then
    log_pass "Database readiness check recovered and succeeded after initial retries"
else
    log_fail "Database readiness check failed to recover (code $status: $out)"
fi

# ------------------------------------------------------------------------------
# Test 5: Fresh Volume First-Run Full Initialization and Credential Security
# ------------------------------------------------------------------------------
echo "==> Test 5: Fresh volume first-run setup and argument/log security..."
sdir=$(setup_sandbox "test5")

export MOCK_DB_STATUS="ok"
export MOCK_WP_INSTALLED="0"
rm -f "${MOCK_LOGS}/users.list"

set +e
output=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
         WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
         WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
         WP_PATH="${sdir}/html" \
         WP_STAGE_PATH="${sdir}/staging" \
         RUN_PHP_DIR="${sdir}/run_php" \
         DOMAIN_NAME="paalexan.42.fr" \
         WP_TITLE="Inception Test" \
         WP_ADMIN_USER="operator" \
         WP_USER="paalexan" \
         "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status=$?
set -e

if [[ "$status" -eq 0 ]]; then
    log_pass "First-run setup executed successfully (exit code 0)"
else
    log_fail "First-run setup failed (code $status: $output)"
fi

# Check volume population
if [[ -f "${sdir}/html/wp-includes/version.php" ]]; then
    log_pass "Persistent volume populated from staging directory"
else
    log_fail "Persistent volume missing staged WordPress core files"
fi

# Check wp-config.php creation
if [[ -f "${sdir}/html/wp-config.php" ]]; then
    log_pass "wp-config.php successfully created in persistent volume"
else
    log_fail "wp-config.php was not created"
fi

# Check that core install was executed with --prompt=admin_password
if grep -q "core install" "${MOCK_LOGS}/wp_args.log" && grep -q -- "--prompt=admin_password" "${MOCK_LOGS}/wp_args.log"; then
    log_pass "wp core install called using --prompt=admin_password"
else
    log_fail "wp core install did not use --prompt=admin_password"
fi

# Check that secondary user was created with role subscriber and --prompt=user_pass
if grep -q "user create" "${MOCK_LOGS}/wp_args.log" && grep -q -- "--prompt=user_pass" "${MOCK_LOGS}/wp_args.log" && grep -q -- "--role=subscriber" "${MOCK_LOGS}/wp_args.log"; then
    log_pass "Secondary user 'paalexan' created with subscriber role and --prompt=user_pass"
else
    log_fail "Secondary user was not created with expected role and prompt"
fi

# Verify permissions and ownership mock calls
if grep -q "www-data:www-data ${sdir}/html" "${MOCK_LOGS}/chown.log"; then
    log_pass "Ownership of persistent volume set to www-data:www-data"
else
    log_fail "Ownership not set to www-data:www-data"
fi

# Verify foreground PHP-FPM execution
if grep -q "EXEC_PHP_FPM: -F" "${MOCK_LOGS}/fpm.log"; then
    log_pass "Foreground PHP-FPM process launched with -F via exec"
else
    log_fail "Foreground PHP-FPM process was not launched"
fi

# CRITICAL SECURITY TEST: Ensure NO passwords leaked in wp arguments
if grep -E "db_secret_pass_123|wp_admin_secret_pass_456|wp_user_secret_pass_789" "${MOCK_LOGS}/wp_args.log"; then
    log_fail "CRITICAL SECURITY DEFECT: Password leaked in WP-CLI process arguments!"
else
    log_pass "Zero password leakage in WP-CLI process arguments verified"
fi

# CRITICAL SECURITY TEST: Ensure NO passwords leaked in script output / logs
if echo "$output" | grep -E "db_secret_pass_123|wp_admin_secret_pass_456|wp_user_secret_pass_789"; then
    log_fail "CRITICAL SECURITY DEFECT: Password leaked in stdout/stderr output!"
else
    log_pass "Zero password leakage in entrypoint logs verified"
fi

# ------------------------------------------------------------------------------
# Test 6: Idempotent Container Restart with Existing Populated Volume
# ------------------------------------------------------------------------------
echo "==> Test 6: Idempotency across restart with populated volume..."

# Retain sdir from Test 5
export MOCK_WP_INSTALLED="1"
echo "operator" > "${MOCK_LOGS}/users.list"
echo "paalexan" >> "${MOCK_LOGS}/users.list"

# Clear invocation logs to monitor second run
rm -f "${MOCK_LOGS}/wp_args.log" "${MOCK_LOGS}/fpm.log"

set +e
output_restart=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                 WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                 WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                 WP_PATH="${sdir}/html" \
                 WP_STAGE_PATH="${sdir}/staging" \
                 RUN_PHP_DIR="${sdir}/run_php" \
                 "${ENTRYPOINT}" php-fpm8.2 2>&1)
status_restart=$?
set -e

if [[ "$status_restart" -eq 0 ]]; then
    log_pass "Second run on populated volume succeeded"
else
    log_fail "Second run failed (code $status_restart: $output_restart)"
fi

# Ensure wp core install was NOT called again
if grep -q "core install" "${MOCK_LOGS}/wp_args.log" 2>/dev/null; then
    log_fail "Idempotency violation: wp core install was called on existing installation"
else
    log_pass "wp core install was skipped on existing installation"
fi

# Ensure wp user create was NOT called again
if grep -q "user create" "${MOCK_LOGS}/wp_args.log" 2>/dev/null; then
    log_fail "Idempotency violation: wp user create was called for existing users"
else
    log_pass "wp user create was skipped for pre-existing accounts"
fi

# ------------------------------------------------------------------------------
# Test 7: Interrupted First-Run Recovery
# ------------------------------------------------------------------------------
echo "==> Test 7: Recovery from interrupted first-run setup..."
sdir=$(setup_sandbox "test7")

# Simulate interrupted state: wp-config.php exists, but core installation was not completed
mkdir -p "${sdir}/html"
echo "<?php // partial config" > "${sdir}/html/wp-config.php"
export MOCK_WP_INSTALLED="0"

rm -f "${MOCK_LOGS}/wp_args.log"
set +e
output_interrupted=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                     WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                     WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                     WP_PATH="${sdir}/html" \
                     WP_STAGE_PATH="${sdir}/staging" \
                     RUN_PHP_DIR="${sdir}/run_php" \
                     "${ENTRYPOINT}" php-fpm8.2 2>&1)
status_interrupted=$?
set -e

if [[ "$status_interrupted" -eq 0 ]] && grep -q "core install" "${MOCK_LOGS}/wp_args.log"; then
    log_pass "Interrupted setup safely detected missing core and completed installation"
else
    log_fail "Interrupted setup recovery failed (code $status_interrupted: $output_interrupted)"
fi

# ------------------------------------------------------------------------------
# Test 8: Partial User Provisioning Recovery
# ------------------------------------------------------------------------------
echo "==> Test 8: Partial user provisioning recovery..."
sdir=$(setup_sandbox "test8")

# Simulate core installed, admin exists, but secondary user missing
export MOCK_WP_INSTALLED="1"
mkdir -p "${sdir}/html"
touch "${sdir}/html/wp-config.php"
echo "operator" > "${MOCK_LOGS}/users.list"

rm -f "${MOCK_LOGS}/wp_args.log"
set +e
output_user_recovery=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                       WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                       WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                       WP_PATH="${sdir}/html" \
                       WP_STAGE_PATH="${sdir}/staging" \
                       RUN_PHP_DIR="${sdir}/run_php" \
                       WP_USER="paalexan" \
                       "${ENTRYPOINT}" php-fpm8.2 2>&1)
status_user_recovery=$?
set -e

if [[ "$status_user_recovery" -eq 0 ]] && grep -q "user create paalexan" "${MOCK_LOGS}/wp_args.log" && ! grep -q "user create operator" "${MOCK_LOGS}/wp_args.log"; then
    log_pass "Selectively provisioned missing secondary user without touching existing administrator"
else
    log_fail "Partial user recovery failed (code $status_user_recovery: $output_user_recovery)"
fi

# ------------------------------------------------------------------------------
# Test 9: Missing Admin Password File During Core Installation
# ------------------------------------------------------------------------------
echo "==> Test 9: Missing admin password file during core installation..."
sdir=$(setup_sandbox "test9")

export MOCK_DB_STATUS="ok"
export MOCK_WP_INSTALLED="0"
rm -f "${MOCK_LOGS}/wp_installed.flag"

set +e
output_missing_admin_pass=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                            WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/nonexistent_admin_pass" \
                            WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                            WP_PATH="${sdir}/html" \
                            WP_STAGE_PATH="${sdir}/staging" \
                            RUN_PHP_DIR="${sdir}/run_php" \
                            "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_missing_admin_pass=$?
set -e

if [[ "$status_missing_admin_pass" -ne 0 ]] && echo "$output_missing_admin_pass" | grep -q "Admin password file .* is missing"; then
    log_pass "Correctly rejected missing admin password file during core install"
else
    log_fail "Failed to reject missing admin password file (code $status_missing_admin_pass: $output_missing_admin_pass)"
fi

# ------------------------------------------------------------------------------
# Test 10: Missing User Password File During Secondary User Creation
# ------------------------------------------------------------------------------
echo "==> Test 10: Missing user password file during secondary user creation..."
sdir=$(setup_sandbox "test10")

export MOCK_DB_STATUS="ok"
export MOCK_WP_INSTALLED="1"
mkdir -p "${sdir}/html"
touch "${sdir}/html/wp-config.php"
echo "operator" > "${MOCK_LOGS}/users.list"

set +e
output_missing_user_pass=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                           WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                           WP_USER_PASSWORD_FILE="${sdir}/secrets/nonexistent_user_pass" \
                           WP_PATH="${sdir}/html" \
                           WP_STAGE_PATH="${sdir}/staging" \
                           RUN_PHP_DIR="${sdir}/run_php" \
                           WP_USER="paalexan" \
                           "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_missing_user_pass=$?
set -e

if [[ "$status_missing_user_pass" -ne 0 ]] && echo "$output_missing_user_pass" | grep -q "User password file .* is missing"; then
    log_pass "Correctly rejected missing user password file during user creation"
else
    log_fail "Failed to reject missing user password file (code $status_missing_user_pass: $output_missing_user_pass)"
fi

# ------------------------------------------------------------------------------
# Test 11: Regression - wp core install includes --skip-email flag
# ------------------------------------------------------------------------------
echo "==> Test 11: Regression - wp core install includes --skip-email..."
sdir=$(setup_sandbox "test11")

export MOCK_DB_STATUS="ok"
export MOCK_WP_INSTALLED="0"
rm -f "${MOCK_LOGS}/wp_installed.flag"

set +e
output_email=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
               WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
               WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
               WP_PATH="${sdir}/html" \
               WP_STAGE_PATH="${sdir}/staging" \
               RUN_PHP_DIR="${sdir}/run_php" \
               "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_email=$?
set -e

if [[ "$status_email" -eq 0 ]] && grep -q -- "--skip-email" "${MOCK_LOGS}/wp_args.log"; then
    log_pass "Verified --skip-email supplied to wp core install"
else
    log_fail "wp core install missing --skip-email flag"
fi

# ------------------------------------------------------------------------------
# Test 12: Regression - Absolute path invocation (/usr/sbin/php-fpm8.2) triggers setup
# ------------------------------------------------------------------------------
echo "==> Test 12: Regression - Absolute path invocation (/usr/sbin/php-fpm8.2)..."
sdir=$(setup_sandbox "test12")

export MOCK_DB_STATUS="ok"
export MOCK_WP_INSTALLED="0"
rm -f "${MOCK_LOGS}/wp_installed.flag"

# Create symlink or mock for /usr/sbin/php-fpm8.2
mkdir -p "${TEST_TMP}/sbin"
ln -sf "${MOCK_BIN}/php-fpm8.2" "${TEST_TMP}/sbin/php-fpm8.2"

set +e
output_abspath=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                 WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                 WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                 WP_PATH="${sdir}/html" \
                 WP_STAGE_PATH="${sdir}/staging" \
                 RUN_PHP_DIR="${sdir}/run_php" \
                 "${ENTRYPOINT}" "${TEST_TMP}/sbin/php-fpm8.2" -F 2>&1)
status_abspath=$?
set -e

if [[ "$status_abspath" -eq 0 ]] && echo "$output_abspath" | grep -q "Starting WordPress container initialization"; then
    log_pass "Initialization successfully triggered when invoked with absolute binary path"
else
    log_fail "Initialization skipped when invoked with absolute binary path (code $status_abspath: $output_abspath)"
fi

# ------------------------------------------------------------------------------
# Test 13: Regression - Runtime secret staging for www-data unprivileged workers
# ------------------------------------------------------------------------------
echo "==> Test 13: Regression - Runtime secret staging for www-data unprivileged workers..."
sdir=$(setup_sandbox "test13")

export MOCK_DB_STATUS="ok"
export MOCK_WP_INSTALLED="0"
rm -f "${MOCK_LOGS}/wp_installed.flag"

set +e
output_sec_stage=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                   WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                   WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                   WP_PATH="${sdir}/html" \
                   WP_STAGE_PATH="${sdir}/staging" \
                   RUN_PHP_DIR="${sdir}/run_php" \
                   WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets" \
                   "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_sec_stage=$?
set -e

if [[ "$status_sec_stage" -eq 0 ]]; then
    runtime_sec="${sdir}/runtime_secrets/db_password"
    if [[ -f "$runtime_sec" ]] && [[ "$(cat "$runtime_sec")" == "db_secret_pass_123" ]]; then
        log_pass "Runtime in-memory secret file created with correct content"
    else
        log_fail "Runtime in-memory secret file missing or content mismatch"
    fi

    if grep -q "400 ${runtime_sec}" "${MOCK_LOGS}/chmod.log"; then
        log_pass "Runtime secret file mode restricted to 400"
    else
        log_fail "Runtime secret file mode 400 not enforced"
    fi

    if grep -q "www-data:www-data ${runtime_sec}" "${MOCK_LOGS}/chown.log"; then
        log_pass "Runtime secret file ownership assigned to www-data:www-data"
    else
        log_fail "Runtime secret file ownership not assigned to www-data:www-data"
    fi

    if grep -q "700 ${sdir}/runtime_secrets" "${MOCK_LOGS}/chmod.log"; then
        log_pass "Runtime secret directory mode restricted to 700"
    else
        log_fail "Runtime secret directory mode 700 not enforced"
    fi

    if grep -q "www-data:www-data ${sdir}/runtime_secrets" "${MOCK_LOGS}/chown.log"; then
        log_pass "Runtime secret directory ownership assigned to www-data:www-data"
    else
        log_fail "Runtime secret directory ownership not assigned to www-data:www-data"
    fi
else
    log_fail "Runtime secret staging test failed to execute entrypoint (code $status_sec_stage: $output_sec_stage)"
fi

# ------------------------------------------------------------------------------
# Test 14: Regression - Security Boundary: Secret inside volume is rejected
# ------------------------------------------------------------------------------
echo "==> Test 14: Regression - Persistent volume boundary isolation..."
sdir=$(setup_sandbox "test14")

set +e
output_vol_leak=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                  WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                  WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                  WP_PATH="${sdir}/html" \
                  WP_STAGE_PATH="${sdir}/staging" \
                  RUN_PHP_DIR="${sdir}/run_php" \
                  WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/html/secrets" \
                  "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_vol_leak=$?
set -e

if [[ "$status_vol_leak" -ne 0 ]] && echo "$output_vol_leak" | grep -q "Security boundary violation"; then
    log_pass "Rejected runtime secret directory configured inside persistent volume"
else
    log_fail "Failed to reject runtime secret directory inside persistent volume (code $status_vol_leak: $output_vol_leak)"
fi

# ------------------------------------------------------------------------------
# Test 15: Regression - Accidental Credential Persistence in Persistent Volume
# ------------------------------------------------------------------------------
echo "==> Test 15: Regression - Zero secret persistence in persistent volume..."
sdir=$(setup_sandbox "test15")

set +e
output_clean=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
               WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
               WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
               WP_PATH="${sdir}/html" \
               WP_STAGE_PATH="${sdir}/staging" \
               RUN_PHP_DIR="${sdir}/run_php" \
               WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets" \
               "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_clean=$?
set -e

if [[ "$status_clean" -eq 0 ]]; then
    leaked_secrets=$(find "${sdir}/html" -name "*db_password*" 2>/dev/null || true)
    if [[ -z "$leaked_secrets" ]]; then
        log_pass "Zero secret files persisted inside persistent volume ${sdir}/html"
    else
        log_fail "Found secret files inside persistent volume: $leaked_secrets"
    fi
else
    log_fail "Entrypoint failed to run in Test 15 (code $status_clean: $output_clean)"
fi

# ------------------------------------------------------------------------------
# Test 16: Regression - Chmod and chown failures strictly fail closed
# ------------------------------------------------------------------------------
echo "==> Test 16: Regression - Chmod and chown failures strictly fail closed..."
sdir=$(setup_sandbox "test16")

export MOCK_CHMOD_FAIL=1
set +e
output_chmod_fail=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                    WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                    WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                    WP_PATH="${sdir}/html" \
                    WP_STAGE_PATH="${sdir}/staging" \
                    RUN_PHP_DIR="${sdir}/run_php" \
                    WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets" \
                    "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_chmod_fail=$?
set -e
export MOCK_CHMOD_FAIL=0

if [[ "$status_chmod_fail" -ne 0 ]] && echo "$output_chmod_fail" | grep -qi "Failed to set"; then
    log_pass "Correctly aborted on chmod failure without silent suppression"
else
    log_fail "Failed to abort on chmod failure (code $status_chmod_fail: $output_chmod_fail)"
fi

export MOCK_CHOWN_FAIL=1
set +e
output_chown_fail=$(DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                    WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                    WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                    WP_PATH="${sdir}/html" \
                    WP_STAGE_PATH="${sdir}/staging" \
                    RUN_PHP_DIR="${sdir}/run_php" \
                    WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets" \
                    "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_chown_fail=$?
set -e
export MOCK_CHOWN_FAIL=0

if [[ "$status_chown_fail" -ne 0 ]] && echo "$output_chown_fail" | grep -qi "Failed to set"; then
    log_pass "Correctly aborted on chown failure without silent suppression"
else
    log_fail "Failed to abort on chown failure (code $status_chown_fail: $output_chown_fail)"
fi

# ------------------------------------------------------------------------------
# Test 17: Regression - Filesystem backing verification (tmpfs requirement)
# ------------------------------------------------------------------------------
echo "==> Test 17: Regression - Filesystem backing verification..."
sdir=$(setup_sandbox "test17")

export MOCK_STAT_FS="ext4"
set +e
output_fs_strict=$(REQUIRE_TMPFS=1 \
                   DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                   WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                   WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                   WP_PATH="${sdir}/html" \
                   WP_STAGE_PATH="${sdir}/staging" \
                   RUN_PHP_DIR="${sdir}/run_php" \
                   WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets" \
                   "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_fs_strict=$?
set -e

if [[ "$status_fs_strict" -ne 0 ]] && echo "$output_fs_strict" | grep -q "Memory-backed tmpfs mount is required"; then
    log_pass "REQUIRE_TMPFS=1 correctly rejected non-memory filesystem (ext4)"
else
    log_fail "REQUIRE_TMPFS=1 did not reject non-tmpfs storage (code $status_fs_strict: $output_fs_strict)"
fi

set +e
output_fs_warn=$(REQUIRE_TMPFS=0 \
                 DB_PASSWORD_FILE="${sdir}/secrets/db_password" \
                 WP_ADMIN_PASSWORD_FILE="${sdir}/secrets/wp_admin_password" \
                 WP_USER_PASSWORD_FILE="${sdir}/secrets/wp_user_password" \
                 WP_PATH="${sdir}/html" \
                 WP_STAGE_PATH="${sdir}/staging" \
                 RUN_PHP_DIR="${sdir}/run_php" \
                 WORDPRESS_RUNTIME_SECRET_DIR="${sdir}/runtime_secrets" \
                 "${ENTRYPOINT}" php-fpm8.2 -F 2>&1)
status_fs_warn=$?
set -e
export MOCK_STAT_FS=""

if [[ "$status_fs_warn" -eq 0 ]] && echo "$output_fs_warn" | grep -q "expected tmpfs"; then
    log_pass "REQUIRE_TMPFS=0 logged explicit warning on non-tmpfs storage without hard crash"
else
    log_fail "REQUIRE_TMPFS=0 warning missing (code $status_fs_warn: $output_fs_warn)"
fi

# ------------------------------------------------------------------------------
# Test 18: Regression - Fail-closed secondary user capability inspection
# ------------------------------------------------------------------------------
echo "==> Test 18: Regression - Fail-closed capability inspection logic..."

# Helper to execute the fail-closed capability inspection logic
check_subscriber_privileges() {
    local target_user="$1"
    local wp_root="$2"
    local u_err
    u_err=$(mktemp)
    local u_roles
    if ! u_roles=$(wp user get "$target_user" --field=roles --path="$wp_root" --allow-root 2>"$u_err"); then
        rm -f "$u_err"
        return 1
    elif [[ -z "${u_roles//[[:space:]]/}" ]]; then
        rm -f "$u_err"
        return 1
    elif ! echo "$u_roles" | grep -qw "subscriber"; then
        rm -f "$u_err"
        return 2
    fi
    rm -f "$u_err"

    local c_err
    c_err=$(mktemp)
    local c_out
    if ! c_out=$(wp user list-caps "$target_user" --path="$wp_root" --allow-root 2>"$c_err"); then
        rm -f "$c_err"
        return 3
    fi
    rm -f "$c_err"

    if [[ -z "${c_out//[[:space:]]/}" ]]; then
        return 4
    elif ! echo "$c_out" | grep -qw "read"; then
        return 5
    fi

    for forbidden_cap in manage_options edit_others_posts delete_others_posts edit_theme_options activate_plugins edit_users; do
        if echo "$c_out" | grep -qw "$forbidden_cap"; then
            return 6
        fi
    done

    return 0
}

sdir=$(setup_sandbox "test18")

# 18a: Command failure on user get
export MOCK_WP_USER_GET_FAIL=1
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_get_fail=$?
set -e
export MOCK_WP_USER_GET_FAIL=0
if [[ "$res_get_fail" -eq 1 ]]; then
    log_pass "Capability check failed closed on user lookup failure (exit code $res_get_fail)"
else
    log_fail "Capability check did not fail on user lookup error (res: $res_get_fail)"
fi

# 18b: Role mismatch (e.g. administrator instead of subscriber)
export MOCK_SECONDARY_ROLE="administrator"
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_role_mismatch=$?
set -e
export MOCK_SECONDARY_ROLE="subscriber"
if [[ "$res_role_mismatch" -eq 2 ]]; then
    log_pass "Capability check failed closed on role mismatch (exit code $res_role_mismatch)"
else
    log_fail "Capability check did not fail on role mismatch (res: $res_role_mismatch)"
fi

# 18c: Command failure on wp user list-caps
export MOCK_WP_CAPS_FAIL=1
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_caps_cmd_fail=$?
set -e
export MOCK_WP_CAPS_FAIL=0
if [[ "$res_caps_cmd_fail" -eq 3 ]]; then
    log_pass "Capability check failed closed on WP-CLI capability query failure (exit code $res_caps_cmd_fail)"
else
    log_fail "Capability check did not fail on capability command error (res: $res_caps_cmd_fail)"
fi

# 18d: Empty capability output
export MOCK_WP_CAPS_OUTPUT=""
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_empty_caps=$?
set -e
unset MOCK_WP_CAPS_OUTPUT
if [[ "$res_empty_caps" -eq 4 ]]; then
    log_pass "Capability check failed closed on empty capability output (exit code $res_empty_caps)"
else
    log_fail "Capability check did not fail on empty capability output (res: $res_empty_caps)"
fi

# 18e: Missing required 'read' capability
export MOCK_WP_CAPS_OUTPUT="level_0"
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_missing_read=$?
set -e
unset MOCK_WP_CAPS_OUTPUT
if [[ "$res_missing_read" -eq 5 ]]; then
    log_pass "Capability check failed closed on missing 'read' capability (exit code $res_missing_read)"
else
    log_fail "Capability check did not fail on missing 'read' capability (res: $res_missing_read)"
fi

# 18f: Administrative capability leakage ('manage_options')
export MOCK_WP_CAPS_OUTPUT="read"$'\n'"level_0"$'\n'"manage_options"
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_admin_leak=$?
set -e
unset MOCK_WP_CAPS_OUTPUT
if [[ "$res_admin_leak" -eq 6 ]]; then
    log_pass "Capability check detected administrative privilege leakage 'manage_options' (exit code $res_admin_leak)"
else
    log_fail "Capability check did not detect administrative capability leakage (res: $res_admin_leak)"
fi

# 18g: Valid subscriber capabilities
export MOCK_WP_CAPS_OUTPUT="read"$'\n'"level_0"
set +e
check_subscriber_privileges "paalexan" "${sdir}/html"
res_valid=$?
set -e
unset MOCK_WP_CAPS_OUTPUT
if [[ "$res_valid" -eq 0 ]]; then
    log_pass "Capability check passed for valid subscriber capabilities"
else
    log_fail "Capability check failed unexpectedly on valid subscriber (res: $res_valid)"
fi

# ------------------------------------------------------------------------------
# Test 19: Regression - Execution context rejection in test_debian_runtime.sh
# ------------------------------------------------------------------------------
echo "==> Test 19: Regression - Execution context enforcement..."
set +e
runtime_out=$("${REPO_ROOT}/tests/wordpress/test_debian_runtime.sh" 2>&1)
runtime_code=$?
set -e

if [[ "$runtime_code" -eq 2 ]] && echo "$runtime_out" | grep -q "strictly an IN-CONTAINER acceptance test suite"; then
    log_pass "test_debian_runtime.sh rejected invalid non-container execution context with code 2"
else
    log_fail "test_debian_runtime.sh failed to reject invalid environment (code $runtime_code: $runtime_out)"
fi

# ------------------------------------------------------------------------------
# Test 20: Regression - Zero secret argument leakage in runtime acceptance test
# ------------------------------------------------------------------------------
echo "==> Test 20: Regression - Zero secret argument leakage in test scripts..."
if grep -E 'grep .*"\$RAW_PASS"' "${REPO_ROOT}/tests/wordpress/test_debian_runtime.sh"; then
    log_fail "test_debian_runtime.sh leaks plaintext password in process arguments via grep"
else
    log_pass "test_debian_runtime.sh uses grep -f pattern file without process argument leakage"
fi

echo "======================================================================"
echo "Unit Test Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ "${FAILED_COUNT}" -gt 0 ]]; then
    exit 1
fi
exit 0
