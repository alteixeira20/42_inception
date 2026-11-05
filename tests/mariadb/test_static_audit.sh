#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Static Security and Compliance Audit
# ==============================================================================
# Audits Dockerfile, MariaDB configuration, entrypoint, healthcheck, and test
# suites against 42 Inception v5.4 and safety guidelines:
# 1. Base image policy (debian:bookworm-slim, no latest tags).
# 2. No hardcoded secrets or credentials.
# 3. No em dashes anywhere in repository owned files.
# 4. Strict shell syntax (bash -n) and strict mode (set -euo pipefail).
# 5. Shell tracing (set -x) prohibition.
# 6. Correct network binding (0.0.0.0, 3306) and skip-name-resolve.
# 7. Foreground daemon exec PID 1 invocation.
# 8. .dockerignore protection of sensitive fixtures.
# 9. Integration test client CLI safety, option file mode, and entrypoint override.
# 10. MariaDB 10.11 bootstrap SQL compatibility (DROP USER, no mysql.user deletion).
# 11. Scoped MariaDB recovery instructions (no whole-stack destruction).
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
MARIADB_DIR="${REPO_ROOT}/srcs/requirements/mariadb"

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
echo "MariaDB Static Compliance and Security Audit"
echo "======================================================================"

# ------------------------------------------------------------------------------
# Check 1: Base image policy and prohibited latest tag
# ------------------------------------------------------------------------------
echo "==> Check 1: Base image policy in Dockerfile..."
DOCKERFILE="${MARIADB_DIR}/Dockerfile"

if grep -qE "^FROM debian:bookworm-slim" "${DOCKERFILE}"; then
    if ! grep -qi "latest" "${DOCKERFILE}"; then
        log_pass "Dockerfile uses debian:bookworm-slim without latest tag"
    else
        log_fail "Dockerfile contains prohibited 'latest' tag"
    fi
else
    log_fail "Dockerfile base image is not debian:bookworm-slim"
fi

# ------------------------------------------------------------------------------
# Check 2: No hardcoded credentials
# ------------------------------------------------------------------------------
echo "==> Check 2: Checking for hardcoded passwords or credentials..."
LEAK_FOUND=0

while IFS= read -r file; do
    # Search for patterns indicating hardcoded passwords
    if grep -inE "password[[:space:]]*=[[:space:]]*['\"][a-zA-Z0-9_\-]+['\"]" "${file}" | grep -v "db_password}" | grep -v "db_root_password}" | grep -v "DB_PASSWORD}" | grep -v "DB_ROOT_PASSWORD}"; then
        log_fail "Suspected hardcoded password in ${file}"
        LEAK_FOUND=1
    fi
done < <(find "${MARIADB_DIR}" -type f ! -name "*.md")

if [[ ${LEAK_FOUND} -eq 0 ]]; then
    log_pass "Zero hardcoded credentials detected in service configuration and scripts"
fi

# ------------------------------------------------------------------------------
# Check 3: Em Dash and En Dash Prohibition Audit
# ------------------------------------------------------------------------------
echo "==> Check 3: Enforcing em dash and en dash prohibition..."
EM_DASH_FOUND=0

SEARCH_PATHS=("${MARIADB_DIR}" "${REPO_ROOT}/tests/mariadb")

for spath in "${SEARCH_PATHS[@]}"; do
    if [[ -d "${spath}" ]]; then
        # Search for Unicode em dash (\u2014) or en dash (\u2013), excluding this test file itself
        MATCHES=$(grep -rn -E $'\u2014|\u2013' "${spath}" 2>/dev/null | grep -v "test_static_audit.sh" || true)
        if [[ -n "${MATCHES}" ]]; then
            log_fail "Prohibited em dash or en dash found in ${spath}:"
            echo "${MATCHES}" >&2
            EM_DASH_FOUND=1
        fi
    fi
done

if [[ ${EM_DASH_FOUND} -eq 0 ]]; then
    log_pass "Verified zero em dashes and en dashes across all owned files"
fi

# ------------------------------------------------------------------------------
# Check 4: Shell Syntax Validation (bash -n)
# ------------------------------------------------------------------------------
echo "==> Check 4: Shell script syntax validation..."
SYNTAX_FAIL=0

while IFS= read -r sh_file; do
    if ! bash -n "${sh_file}"; then
        log_fail "Syntax error in ${sh_file}"
        SYNTAX_FAIL=1
    fi
done < <(find "${MARIADB_DIR}" "${REPO_ROOT}/tests/mariadb" -type f -name "*.sh")

if [[ ${SYNTAX_FAIL} -eq 0 ]]; then
    log_pass "All shell scripts passed strict bash -n syntax validation"
fi

# ------------------------------------------------------------------------------
# Check 5: Shell Strict Mode and Tracing Prohibition
# ------------------------------------------------------------------------------
echo "==> Check 5: Strict mode (set -euo pipefail) and tracing prohibition..."
STRICT_FAIL=0

while IFS= read -r sh_file; do
    if ! grep -q "set -euo pipefail" "${sh_file}"; then
        log_fail "Script missing 'set -euo pipefail': ${sh_file}"
        STRICT_FAIL=1
    fi
    if grep -E "set -x|set -o xtrace" "${sh_file}"; then
        log_fail "Script contains dangerous tracing 'set -x': ${sh_file}"
        STRICT_FAIL=1
    fi
done < <(find "${MARIADB_DIR}" -type f -name "*.sh")

if [[ ${STRICT_FAIL} -eq 0 ]]; then
    log_pass "All service scripts enforce strict mode without secret-leaking shell tracing"
fi

# ------------------------------------------------------------------------------
# Check 6: MariaDB Network Configuration
# ------------------------------------------------------------------------------
echo "==> Check 6: MariaDB network configuration audit..."
CNF_FILE="${MARIADB_DIR}/conf/mariadb.cnf"

if [[ -f "${CNF_FILE}" ]]; then
    BIND_OK=0; grep -qE "bind-address[[:space:]]*=[[:space:]]*0\.0\.0\.0" "${CNF_FILE}" && BIND_OK=1
    PORT_OK=0; grep -qE "port[[:space:]]*=[[:space:]]*3306" "${CNF_FILE}" && PORT_OK=1
    NAME_OK=0; grep -q "skip-name-resolve" "${CNF_FILE}" && NAME_OK=1
    LOG_OK=1; grep -qE "log_error[[:space:]]*=" "${CNF_FILE}" && LOG_OK=0

    if [[ ${BIND_OK} -eq 1 ]] && [[ ${PORT_OK} -eq 1 ]] && [[ ${NAME_OK} -eq 1 ]] && [[ ${LOG_OK} -eq 1 ]]; then
        log_pass "mariadb.cnf: bind-address=0.0.0.0, port=3306, skip-name-resolve active, stdout logging preserved"
    else
        log_fail "mariadb.cnf network or logging settings check failed"
    fi
else
    log_fail "Missing configuration file ${CNF_FILE}"
fi

# ------------------------------------------------------------------------------
# Check 7: PID 1 Foreground Server Exec Invocation
# ------------------------------------------------------------------------------
echo "==> Check 7: Foreground daemon exec invocation check..."
ENTRYPOINT="${MARIADB_DIR}/tools/entrypoint.sh"

if grep -q "exec /usr/sbin/mariadbd" "${ENTRYPOINT}" && grep -q "exec \"\$@\"" "${ENTRYPOINT}"; then
    if ! grep -qE "while true; sleep|tail -f /dev/null" "${ENTRYPOINT}"; then
        log_pass "Entrypoint hands over execution directly via exec without keepalive loops"
    else
        log_fail "Entrypoint contains artificial keepalive loops"
    fi
else
    log_fail "Entrypoint does not use exec for PID 1 handover"
fi

# ------------------------------------------------------------------------------
# Check 8: .dockerignore Protection
# ------------------------------------------------------------------------------
echo "==> Check 8: .dockerignore exclusion rules..."
DOCKERIGNORE="${MARIADB_DIR}/.dockerignore"

if [[ -f "${DOCKERIGNORE}" ]]; then
    if grep -q "\.git" "${DOCKERIGNORE}" && grep -q "\*\.env\*" "${DOCKERIGNORE}" && grep -q "\*\.key" "${DOCKERIGNORE}"; then
        log_pass ".dockerignore excludes Git metadata, environment files, and private keys"
    else
        log_fail ".dockerignore missing critical exclusions"
    fi
else
    log_fail "Missing .dockerignore file in MariaDB directory"
fi

# ------------------------------------------------------------------------------
# Check 9: Integration Test Client CLI Security and Entrypoint Override Audit
# ------------------------------------------------------------------------------
echo "==> Check 9: Integration test SQL client security and entrypoint audit..."
INTEGRATION_SCRIPT="${REPO_ROOT}/tests/mariadb/integration_debian.sh"

if [[ -f "${INTEGRATION_SCRIPT}" ]]; then
    INT_CLI_OK=1

    # Verify zero password-bearing arguments in docker run or client commands
    if grep -E -- "(^|[[:space:]])-p[^[:space:]-]+|--password=" "${INTEGRATION_SCRIPT}"; then
        log_fail "Password-bearing CLI argument found in integration_debian.sh"
        INT_CLI_OK=0
    fi

    # Verify all client invocations explicitly override entrypoint
    CLIENT_RUN_COUNT=$(grep -c "docker run --rm" "${INTEGRATION_SCRIPT}" || true)
    ENTRYPOINT_OVERRIDE_COUNT=$(grep -c -- "--entrypoint mariadb" "${INTEGRATION_SCRIPT}" || true)

    if [[ "${CLIENT_RUN_COUNT}" -eq 0 ]] || [[ "${CLIENT_RUN_COUNT}" -ne "${ENTRYPOINT_OVERRIDE_COUNT}" ]]; then
        log_fail "Client container invocations missing explicit --entrypoint override (${ENTRYPOINT_OVERRIDE_COUNT}/${CLIENT_RUN_COUNT})"
        INT_CLI_OK=0
    fi

    # Verify option files are created with mode 0600 and mounted read-only (:ro)
    if ! grep -q "chmod 600.*\.cnf" "${INTEGRATION_SCRIPT}"; then
        log_fail "integration_debian.sh does not enforce mode 0600 on client option files"
        INT_CLI_OK=0
    fi

    if ! grep -q -- "-v.*\.cnf:.*:ro" "${INTEGRATION_SCRIPT}"; then
        log_fail "integration_debian.sh does not mount client option files read-only (:ro)"
        INT_CLI_OK=0
    fi

    # Verify MariaDB client passes --defaults-extra-file before other client options
    if ! grep -q -- "--defaults-extra-file=" "${INTEGRATION_SCRIPT}"; then
        log_fail "integration_debian.sh does not use --defaults-extra-file"
        INT_CLI_OK=0
    fi

    # Verify isolated test image tag is used instead of colliding with production tag
    if grep -q "docker build.*-t mariadb:inception" "${INTEGRATION_SCRIPT}"; then
        log_fail "integration_debian.sh inappropriately builds directly to production tag mariadb:inception"
        INT_CLI_OK=0
    fi

    if [[ ${INT_CLI_OK} -eq 1 ]]; then
        log_pass "integration_debian.sh passes all client CLI safety, 0600 option file, and entrypoint override checks"
    fi
else
    log_fail "Missing integration test script ${INTEGRATION_SCRIPT}"
fi

# ------------------------------------------------------------------------------
# Check 10: MariaDB 10.11 Bootstrap SQL Compatibility Audit
# ------------------------------------------------------------------------------
echo "==> Check 10: MariaDB 10.11 bootstrap SQL compatibility audit..."
ENTRYPOINT_SH="${MARIADB_DIR}/tools/entrypoint.sh"

if [[ -f "${ENTRYPOINT_SH}" ]]; then
    BOOTSTRAP_OK=1

    # Prohibit direct DELETE FROM mysql.user view
    if grep -q "DELETE FROM mysql\.user" "${ENTRYPOINT_SH}"; then
        log_fail "entrypoint.sh contains prohibited 'DELETE FROM mysql.user' statement (incompatible with MariaDB 10.11 view)"
        BOOTSTRAP_OK=0
    fi

    # Require supported DROP USER statements for anonymous users and remote root
    if ! grep -q "DROP USER IF EXISTS ''@'localhost'" "${ENTRYPOINT_SH}" || \
       ! grep -q "DROP USER IF EXISTS 'root'@'%'" "${ENTRYPOINT_SH}"; then
        log_fail "entrypoint.sh missing supported DROP USER statements for anonymous or remote root accounts"
        BOOTSTRAP_OK=0
    fi

    # Internal account tables must be managed through account DDL.
    if grep -Eqi '(DELETE[[:space:]]+FROM|UPDATE|INSERT[[:space:]]+INTO|REPLACE[[:space:]]+INTO)[[:space:]]+mysql\.(global_priv|user)' "${ENTRYPOINT_SH}"; then
        log_fail "entrypoint.sh directly modifies MariaDB account tables"
        BOOTSTRAP_OK=0
    fi

    if [[ ${BOOTSTRAP_OK} -eq 1 ]]; then
        log_pass "entrypoint.sh bootstrap SQL complies with MariaDB 10.11 account management standards"
    fi
else
    log_fail "Missing entrypoint script ${ENTRYPOINT_SH}"
fi

# ------------------------------------------------------------------------------
# Check 11: Scoped MariaDB Recovery Procedure Audit
# ------------------------------------------------------------------------------
echo "==> Check 11: Scoped MariaDB recovery procedure audit..."

if [[ -f "${ENTRYPOINT_SH}" ]]; then
    RECOVERY_OK=1

    # Prohibit recommending whole-stack destructive cleanup in service-level diagnostic output
    if grep -q "make fclean" "${ENTRYPOINT_SH}"; then
        log_fail "entrypoint.sh inappropriately recommends whole-stack destructive 'make fclean' for single-service recovery"
        RECOVERY_OK=0
    fi

    # Require scoped volume recovery guidance
    if ! grep -q "docker volume rm inception_mariadb_data" "${ENTRYPOINT_SH}"; then
        log_fail "entrypoint.sh missing scoped MariaDB volume recovery guidance"
        RECOVERY_OK=0
    fi

    if [[ ${RECOVERY_OK} -eq 1 ]]; then
        log_pass "entrypoint.sh recovery procedure is strictly scoped to MariaDB volume"
    fi
else
    log_fail "Missing entrypoint script ${ENTRYPOINT_SH}"
fi

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
echo "======================================================================"
echo "Static Compliance Audit Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ ${FAILED_COUNT} -gt 0 ]]; then
    exit 1
fi
exit 0
