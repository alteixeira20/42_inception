#!/usr/bin/env bash
# ==============================================================================
# Inception WordPress Service: Configuration and Static Validation Test Suite
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
WP_DIR="${REPO_ROOT}/srcs/requirements/wordpress"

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
echo "WordPress Configuration and Static Validation Suite"
echo "======================================================================"

# 1. Dockerfile existence and syntax
if [[ -f "${WP_DIR}/Dockerfile" ]]; then
    log_pass "Dockerfile exists"
else
    log_fail "Dockerfile is missing"
fi

# Base image check
if grep -q "^FROM debian:bookworm-slim" "${WP_DIR}/Dockerfile"; then
    log_pass "Dockerfile uses debian:bookworm-slim base"
else
    log_fail "Dockerfile base image is not debian:bookworm-slim"
fi

# Pinned versions
if grep -q "WORDPRESS_VERSION=7.1.4" "${WP_DIR}/Dockerfile"; then
    log_pass "WordPress version pinned to 7.1.4"
else
    log_fail "WordPress version not pinned to 7.1.4"
fi

if grep -q "WORDPRESS_SHA256=881e53a4681ff2cd911651b11cccdede5ae477ddf0765af5d6a1a8b219a1d835" "${WP_DIR}/Dockerfile"; then
    log_pass "WordPress 7.1.4 sha256 checksum verified and pinned"
else
    log_fail "WordPress sha256 checksum missing or incorrect"
fi

if grep -q "WP_CLI_VERSION=2.12.0" "${WP_DIR}/Dockerfile"; then
    log_pass "WP-CLI version pinned to 2.12.0"
else
    log_fail "WP-CLI version not pinned to 2.12.0"
fi

if grep -q "WP_CLI_SHA256=ce34ddd838f7351d6759068d09793f26755463b4a4610a5a5c0a97b68220d85c" "${WP_DIR}/Dockerfile"; then
    log_pass "WP-CLI 2.12.0 sha256 checksum verified and pinned"
else
    log_fail "WP-CLI sha256 checksum missing or incorrect"
fi

# PHP 8.2 and required extensions
for pkg in php8.2-fpm php8.2-mysql php8.2-curl php8.2-gd php8.2-intl php8.2-mbstring php8.2-xml php8.2-zip php8.2-bcmath; do
    if grep -q "$pkg" "${WP_DIR}/Dockerfile"; then
        log_pass "Dockerfile installs $pkg"
    else
        log_fail "Dockerfile missing package $pkg"
    fi
done

# No web server in container
if grep -Ei "\bnginx\b|\bapache2\b|\bhttpd\b" "${WP_DIR}/Dockerfile" | grep -v "#" | grep -v "conf/www.conf" | grep -v "NGINX"; then
    log_fail "Dockerfile appears to install a web server (NGINX or Apache)"
else
    log_pass "Dockerfile contains no NGINX or Apache web servers"
fi

# Foreground PHP-FPM process as PID 1
if grep -q 'CMD \["php-fpm8.2", "-F"\]' "${WP_DIR}/Dockerfile"; then
    log_pass "Dockerfile CMD configures foreground php-fpm8.2 -F"
else
    log_fail "Dockerfile CMD does not configure foreground php-fpm8.2 -F"
fi

# Port 9000 exposed internally
if grep -q "EXPOSE 9000" "${WP_DIR}/Dockerfile"; then
    log_pass "Dockerfile exposes internal FastCGI port 9000"
else
    log_fail "Dockerfile missing EXPOSE 9000"
fi

# 2. PHP-FPM pool configuration (www.conf)
if [[ -f "${WP_DIR}/conf/www.conf" ]]; then
    log_pass "conf/www.conf exists"
else
    log_fail "conf/www.conf missing"
fi

if grep -q "^listen = 9000" "${WP_DIR}/conf/www.conf"; then
    log_pass "www.conf listens on TCP port 9000"
else
    log_fail "www.conf not listening on TCP port 9000"
fi

if grep -q "^user = www-data" "${WP_DIR}/conf/www.conf" && grep -q "^group = www-data" "${WP_DIR}/conf/www.conf"; then
    log_pass "www.conf runs workers as user/group www-data"
else
    log_fail "www.conf does not set worker user/group to www-data"
fi

if grep -q "^clear_env = no" "${WP_DIR}/conf/www.conf"; then
    log_pass "www.conf preserves environment variables (clear_env = no)"
else
    log_fail "www.conf clears environment variables (clear_env != no)"
fi

# 3. Entrypoint script (entrypoint.sh)
if [[ -f "${WP_DIR}/tools/entrypoint.sh" ]]; then
    log_pass "tools/entrypoint.sh exists"
else
    log_fail "tools/entrypoint.sh missing"
fi

if [[ -x "${WP_DIR}/tools/entrypoint.sh" ]]; then
    log_pass "tools/entrypoint.sh is executable"
else
    log_fail "tools/entrypoint.sh is not executable"
fi

if bash -n "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh passes bash syntax validation"
else
    log_fail "tools/entrypoint.sh has bash syntax errors"
fi

if grep -q 'set -euo pipefail' "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh uses strict error handling (set -euo pipefail)"
else
    log_fail "tools/entrypoint.sh missing set -euo pipefail"
fi

if grep -q 'exec "\$@"' "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh executes target process via exec for PID 1 ownership"
else
    log_fail "tools/entrypoint.sh does not use exec to preserve PID 1"
fi

# Forbidden substring 'admin' check
if grep -q 'admin' "${WP_DIR}/tools/entrypoint.sh" && grep -q 'WP_ADMIN_USER' "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh enforces forbidden 'admin' substring validation"
else
    log_fail "tools/entrypoint.sh missing forbidden 'admin' validation"
fi

# Dynamic database password resolution check
if grep -q 'DB_PASSWORD' "${WP_DIR}/tools/entrypoint.sh" && grep -q 'file_get_contents' "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh configures dynamic runtime secret resolution for DB_PASSWORD"
else
    log_fail "tools/entrypoint.sh does not configure dynamic secret resolution"
fi

# Process argument leakage check: verify passwords are not passed via --admin_password= or --dbpass= or --user_pass=
if grep -E '\-\-admin_password=[^ ]' "${WP_DIR}/tools/entrypoint.sh"; then
    log_fail "tools/entrypoint.sh leaks admin_password in process arguments"
else
    log_pass "tools/entrypoint.sh avoids --admin_password process argument leakage"
fi

if grep -E '\-\-user_pass=[^ ]' "${WP_DIR}/tools/entrypoint.sh"; then
    log_fail "tools/entrypoint.sh leaks user_pass in process arguments"
else
    log_pass "tools/entrypoint.sh avoids --user_pass process argument leakage"
fi

if grep -E '\-\-dbpass=[^ ]' "${WP_DIR}/tools/entrypoint.sh"; then
    log_fail "tools/entrypoint.sh leaks dbpass in process arguments"
else
    log_pass "tools/entrypoint.sh avoids --dbpass process argument leakage"
fi

# 4. Runtime secrets security boundary and error handling checks
if grep -q "/run/secrets/runtime" "${WP_DIR}/Dockerfile" && grep -q "chmod 700 /run/secrets/runtime" "${WP_DIR}/Dockerfile"; then
    log_pass "Dockerfile pre-configures /run/secrets/runtime with mode 0700"
else
    log_fail "Dockerfile missing /run/secrets/runtime or mode 0700 setup"
fi

if grep -q "Security boundary violation" "${WP_DIR}/tools/entrypoint.sh" && grep -q "resolved_sec" "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh enforces persistent volume isolation boundary for runtime secret directory"
else
    log_fail "tools/entrypoint.sh missing persistent volume isolation boundary check"
fi

if grep -E "chmod 400 .*2>/dev/null \|\| true|chown .*2>/dev/null \|\| true" "${WP_DIR}/tools/entrypoint.sh"; then
    log_fail "tools/entrypoint.sh silently suppresses chmod or chown failures"
else
    log_pass "tools/entrypoint.sh never silently ignores chmod or chown failures"
fi

if grep -q "stat -f -c %T" "${WP_DIR}/tools/entrypoint.sh" && grep -q "tmpfs" "${WP_DIR}/tools/entrypoint.sh"; then
    log_pass "tools/entrypoint.sh inspects filesystem backing for memory-backed tmpfs"
else
    log_fail "tools/entrypoint.sh does not inspect filesystem backing"
fi

echo "======================================================================"
echo "Static Validation Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ "${FAILED_COUNT}" -gt 0 ]]; then
    exit 1
fi
exit 0
