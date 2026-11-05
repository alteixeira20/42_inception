#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Healthcheck Invariant Test Suite
# ==============================================================================
# Validates the readiness contract of docker-healthcheck.sh:
# 1. Distinguishes active bootstrap from healthy server.
# 2. Rejects unreadable or empty secrets.
# 3. Creates restricted temporary option files (0600).
# 4. Removes temporary option files on all exit paths.
# 5. Executes real authenticated query without leaking passwords on CLI.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
HEALTHCHECK="${REPO_ROOT}/srcs/requirements/mariadb/tools/docker-healthcheck.sh"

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
echo "MariaDB Healthcheck Invariant Test Suite"
echo "======================================================================"

TEST_HARNESS_DIR=$(mktemp -d /tmp/mariadb_hc_test_XXXXXX)
trap 'rm -rf "${TEST_HARNESS_DIR}"' EXIT

MOCK_BIN="${TEST_HARNESS_DIR}/bin"
MOCK_LOGS="${TEST_HARNESS_DIR}/logs"
MOCK_DATA="${TEST_HARNESS_DIR}/data"
MOCK_SECRETS="${TEST_HARNESS_DIR}/secrets"

mkdir -p "${MOCK_BIN}" "${MOCK_LOGS}" "${MOCK_DATA}" "${MOCK_SECRETS}"

# Mocks
cat <<'EOF' > "${MOCK_BIN}/mariadb-admin"
#!/usr/bin/env bash
echo "$*" >> "${MOCK_LOGS}/hc_mariadb_admin.log"
action="${!#}"
for arg in "$@"; do
    if [[ "${arg}" == --defaults-extra-file=* ]]; then
        cnf="${arg#--defaults-extra-file=}"
        if [[ -f "${cnf}" ]]; then
            perm=$(stat -c "%a" "${cnf}")
            echo "HC_CNF_PERM:${perm}" >> "${MOCK_LOGS}/hc_mariadb_admin.log"
            cat "${cnf}" >> "${MOCK_LOGS}/hc_cnf_dump.log"
        fi
    fi
done

if [[ "${MOCK_ADMIN_FAIL:-0}" -eq 1 ]]; then
    exit 1
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/mariadb-admin"

cat <<'EOF' > "${MOCK_BIN}/mariadb"
#!/usr/bin/env bash
echo "$*" >> "${MOCK_LOGS}/hc_mariadb.log"
for arg in "$@"; do
    if [[ "${arg}" == --defaults-extra-file=* ]]; then
        cnf="${arg#--defaults-extra-file=}"
        if [[ -f "${cnf}" ]]; then
            perm=$(stat -c "%a" "${cnf}")
            echo "HC_CLIENT_CNF_PERM:${perm}" >> "${MOCK_LOGS}/hc_mariadb.log"
        fi
    fi
done

if [[ "${MOCK_QUERY_FAIL:-0}" -eq 1 ]]; then
    exit 1
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/mariadb"

export PATH="${MOCK_BIN}:${PATH}"
export MOCK_LOGS

run_hc() {
    local data_dir="$1"
    local secrets_dir="$2"
    shift 2

    local test_script="${TEST_HARNESS_DIR}/run_test_hc.sh"
    sed \
        -e "s|DATA_DIR=\"/var/lib/mysql\"|DATA_DIR=\"${data_dir}\"|g" \
        -e "s|USER_SECRET_FILE=\"/run/secrets/db_password\"|USER_SECRET_FILE=\"${secrets_dir}/db_password\"|g" \
        "${HEALTHCHECK}" > "${test_script}"
    chmod +x "${test_script}"

    "${test_script}" "$@"
}

# ------------------------------------------------------------------------------
# Test 1: Bootstrap in progress (no marker file) returns 1
# ------------------------------------------------------------------------------
echo "==> Test 1: Active bootstrap / uninitialized data directory..."
HC1_DATA="${TEST_HARNESS_DIR}/hc1_data"
HC1_SECRETS="${TEST_HARNESS_DIR}/hc1_secrets"
mkdir -p "${HC1_DATA}" "${HC1_SECRETS}"
echo "user_pass_123" > "${HC1_SECRETS}/db_password"

HC1_EXIT=0
HC1_OUT=$(run_hc "${HC1_DATA}" "${HC1_SECRETS}" 2>&1) || HC1_EXIT=$?

if [[ ${HC1_EXIT} -ne 0 ]] && echo "${HC1_OUT}" | grep -q "UNREADY.*bootstrap is in progress"; then
    log_pass "Uninitialized database correctly reports UNREADY and returns 1"
else
    log_fail "Uninitialized database failed to report bootstrap in progress"
fi

# ------------------------------------------------------------------------------
# Test 2: Missing db_password secret returns 1
# ------------------------------------------------------------------------------
echo "==> Test 2: Missing db_password secret..."
HC2_DATA="${TEST_HARNESS_DIR}/hc2_data"
HC2_SECRETS="${TEST_HARNESS_DIR}/hc2_secrets"
mkdir -p "${HC2_DATA}" "${HC2_SECRETS}"
touch "${HC2_DATA}/.init_complete"

HC2_EXIT=0
HC2_OUT=$(run_hc "${HC2_DATA}" "${HC2_SECRETS}" 2>&1) || HC2_EXIT=$?

if [[ ${HC2_EXIT} -ne 0 ]] && echo "${HC2_OUT}" | grep -qi "password secret.*missing"; then
    log_pass "Missing db_password secret correctly reports UNREADY and returns 1"
else
    log_fail "Missing db_password secret was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 3: Empty db_password secret returns 1
# ------------------------------------------------------------------------------
echo "==> Test 3: Empty db_password secret..."
HC3_DATA="${TEST_HARNESS_DIR}/hc3_data"
HC3_SECRETS="${TEST_HARNESS_DIR}/hc3_secrets"
mkdir -p "${HC3_DATA}" "${HC3_SECRETS}"
touch "${HC3_DATA}/.init_complete"
touch "${HC3_SECRETS}/db_password"

HC3_EXIT=0
HC3_OUT=$(run_hc "${HC3_DATA}" "${HC3_SECRETS}" 2>&1) || HC3_EXIT=$?

if [[ ${HC3_EXIT} -ne 0 ]] && echo "${HC3_OUT}" | grep -q "secret is empty"; then
    log_pass "Empty db_password secret correctly reports UNREADY and returns 1"
else
    log_fail "Empty db_password secret was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 4: Fully Healthy Database Returns 0 and Validates Option File
# ------------------------------------------------------------------------------
echo "==> Test 4: Fully initialized and ready database returns 0..."
HC4_DATA="${TEST_HARNESS_DIR}/hc4_data"
HC4_SECRETS="${TEST_HARNESS_DIR}/hc4_secrets"
mkdir -p "${HC4_DATA}" "${HC4_SECRETS}"
touch "${HC4_DATA}/.init_complete"
echo "secret_app_pw" > "${HC4_SECRETS}/db_password"

: > "${MOCK_LOGS}/hc_mariadb_admin.log"
: > "${MOCK_LOGS}/hc_mariadb.log"
: > "${MOCK_LOGS}/hc_cnf_dump.log"

HC4_EXIT=0
run_hc "${HC4_DATA}" "${HC4_SECRETS}" || HC4_EXIT=$?

if [[ ${HC4_EXIT} -eq 0 ]] && grep -q "HC_CNF_PERM:600" "${MOCK_LOGS}/hc_mariadb_admin.log"; then
    log_pass "Healthy database probe succeeded (exit 0) using 0600 option file"
else
    log_fail "Healthy database probe failed"
fi

# ------------------------------------------------------------------------------
# Test 5: Temporary Option File Cleared After Execution
# ------------------------------------------------------------------------------
echo "==> Test 5: Verifying temporary client option file was safely deleted..."
LEFTOVER_CNF=$(find /tmp -maxdepth 1 -name "healthcheck_*.cnf" 2>/dev/null | wc -l)

if [[ "${LEFTOVER_CNF}" -eq 0 ]]; then
    log_pass "Temporary healthcheck option file cleanly deleted on completion"
else
    log_fail "Temporary healthcheck option file was leaked in /tmp"
fi

# ------------------------------------------------------------------------------
# Test 6: Authenticated Ping Failure Returns 1
# ------------------------------------------------------------------------------
echo "==> Test 6: Ping failure returns 1..."
HC6_EXIT=0
MOCK_ADMIN_FAIL=1 run_hc "${HC4_DATA}" "${HC4_SECRETS}" >/dev/null 2>&1 || HC6_EXIT=$?

if [[ ${HC6_EXIT} -ne 0 ]]; then
    log_pass "Ping failure correctly reports UNREADY (exit 1)"
else
    log_fail "Ping failure was not detected"
fi

# ------------------------------------------------------------------------------
# Test 7: Authenticated Query Failure Returns 1
# ------------------------------------------------------------------------------
echo "==> Test 7: Query failure returns 1..."
HC7_EXIT=0
MOCK_QUERY_FAIL=1 run_hc "${HC4_DATA}" "${HC4_SECRETS}" >/dev/null 2>&1 || HC7_EXIT=$?

if [[ ${HC7_EXIT} -ne 0 ]]; then
    log_pass "Query failure correctly reports UNREADY (exit 1)"
else
    log_fail "Query failure was not detected"
fi

# ------------------------------------------------------------------------------
# Test 8: Zero Passwords Exposed in Command Line Arguments
# ------------------------------------------------------------------------------
echo "==> Test 8: CLI argument leakage check during healthcheck..."
LEAK_FOUND=0
for log_file in "${MOCK_LOGS}"/hc_mariadb*.log; do
    if grep -E -- "(^|[[:space:]])-p[^[:space:]-]+|--password=" "${log_file}"; then
        log_fail "Password leaked on CLI in ${log_file}"
        LEAK_FOUND=1
    fi
done

if [[ ${LEAK_FOUND} -eq 0 ]]; then
    log_pass "Zero password arguments in healthcheck CLI invocations"
fi

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
echo "======================================================================"
echo "Healthcheck Invariant Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ ${FAILED_COUNT} -gt 0 ]]; then
    exit 1
fi
exit 0
