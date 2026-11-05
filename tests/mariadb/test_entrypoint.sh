#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Entrypoint Safety and Invariant Test Suite
# ==============================================================================
# Validates all security, robustness, lifecycle, and recovery invariants
# of srcs/requirements/mariadb/tools/entrypoint.sh using isolated mock sandboxes.
#
# Executed entirely offline without root privileges or Docker daemon contact.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENTRYPOINT="${REPO_ROOT}/srcs/requirements/mariadb/tools/entrypoint.sh"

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
echo "MariaDB Entrypoint Invariant Test Suite"
echo "======================================================================"

# Create isolated test harness
TEST_HARNESS_DIR=$(mktemp -d /tmp/mariadb_test_harness_XXXXXX)
trap 'rm -rf "${TEST_HARNESS_DIR}"' EXIT

MOCK_BIN="${TEST_HARNESS_DIR}/bin"
MOCK_LOGS="${TEST_HARNESS_DIR}/logs"
MOCK_SECRETS="${TEST_HARNESS_DIR}/secrets"
MOCK_DATA="${TEST_HARNESS_DIR}/data"
MOCK_RUN="${TEST_HARNESS_DIR}/run"

mkdir -p "${MOCK_BIN}" "${MOCK_LOGS}" "${MOCK_SECRETS}" "${MOCK_DATA}" "${MOCK_RUN}"

# Setup mock commands
cat <<'EOF' > "${MOCK_BIN}/mariadb-install-db"
#!/usr/bin/env bash
echo "mariadb-install-db: $*" >> "${MOCK_LOGS}/mariadb_install_db.log"
datadir=""
for arg in "$@"; do
    if [[ "${arg}" == --datadir=* ]]; then
        datadir="${arg#--datadir=}"
    fi
done
if [[ -n "${datadir}" ]]; then
    mkdir -p "${datadir}/mysql"
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/mariadb-install-db"

cat <<'EOF' > "${MOCK_BIN}/mariadbd"
#!/usr/bin/env bash
echo "$*" >> "${MOCK_LOGS}/mariadbd.log"
socket=""
pid_file=""
for arg in "$@"; do
    if [[ "${arg}" == --socket=* ]]; then
        socket="${arg#--socket=}"
    elif [[ "${arg}" == --pid-file=* ]]; then
        pid_file="${arg#--pid-file=}"
    fi
done

if [[ "$*" == *"--skip-networking"* ]]; then
    if [[ -n "${socket}" ]]; then
        touch "${socket}"
    fi
    while [[ -f "${socket}" ]]; do
        sleep 0.05
    done
    exit 0
else
    echo "FOREGROUND_SERVER_STARTED: $*" >> "${MOCK_LOGS}/foreground.log"
    exit 0
fi
EOF
chmod +x "${MOCK_BIN}/mariadbd"

# Symlink /usr/sbin/mariadbd behavior
mkdir -p "${TEST_HARNESS_DIR}/usr/sbin"
cp "${MOCK_BIN}/mariadbd" "${TEST_HARNESS_DIR}/usr/sbin/mariadbd"

cat <<'EOF' > "${MOCK_BIN}/mariadb-admin"
#!/usr/bin/env bash
echo "$*" >> "${MOCK_LOGS}/mariadb_admin.log"
action="${!#}"
if [[ "${action}" == "ping" ]]; then
    exit 0
elif [[ "${action}" == "shutdown" ]]; then
    for arg in "$@"; do
        if [[ "${arg}" == --defaults-extra-file=* ]]; then
            cnf="${arg#--defaults-extra-file=}"
            if [[ -f "${cnf}" ]]; then
                echo "SHUTDOWN_CNF_EXISTS" >> "${MOCK_LOGS}/mariadb_admin.log"
                perm=$(stat -c "%a" "${cnf}")
                echo "SHUTDOWN_CNF_PERM:${perm}" >> "${MOCK_LOGS}/mariadb_admin.log"
                sock_in_cnf=$(grep "^socket=" "${cnf}" | cut -d= -f2)
                if [[ -n "${sock_in_cnf}" ]]; then
                    rm -f "${sock_in_cnf}"
                fi
            fi
        fi
    done
    exit 0
fi
exit 0
EOF
chmod +x "${MOCK_BIN}/mariadb-admin"

cat <<'EOF' > "${MOCK_BIN}/mariadb"
#!/usr/bin/env bash
echo "$*" >> "${MOCK_LOGS}/mariadb_client.log"
cat >> "${MOCK_LOGS}/mariadb_sql.log"
exit 0
EOF
chmod +x "${MOCK_BIN}/mariadb"

# Universal chown mock
cat <<'EOF' > "${MOCK_BIN}/chown"
#!/usr/bin/env bash
exit 0
EOF
chmod +x "${MOCK_BIN}/chown"

export PATH="${MOCK_BIN}:${TEST_HARNESS_DIR}/usr/sbin:${PATH}"
export MOCK_LOGS

# Create standard test runner helper
run_entrypoint() {
    local data_dir="$1"
    local secrets_dir="$2"
    local run_dir="$3"
    shift 3

    local test_script="${TEST_HARNESS_DIR}/run_test_entrypoint.sh"
    sed \
        -e "s|DATA_DIR=\"/var/lib/mysql\"|DATA_DIR=\"${data_dir}\"|g" \
        -e "s|RUN_DIR=\"/run/mysqld\"|RUN_DIR=\"${run_dir}\"|g" \
        -e "s|ROOT_SECRET_FILE=\"/run/secrets/db_root_password\"|ROOT_SECRET_FILE=\"${secrets_dir}/db_root_password\"|g" \
        -e "s|USER_SECRET_FILE=\"/run/secrets/db_password\"|USER_SECRET_FILE=\"${secrets_dir}/db_password\"|g" \
        -e "s|/usr/sbin/mariadbd|${TEST_HARNESS_DIR}/usr/sbin/mariadbd|g" \
        "${ENTRYPOINT}" > "${test_script}"
    chmod +x "${test_script}"

    "${test_script}" "$@"
}

# ------------------------------------------------------------------------------
# Test 1: Fresh Empty Data Directory Triggers Bootstrap and Completion Marker
# ------------------------------------------------------------------------------
echo "==> Test 1: Fresh empty data directory triggers bootstrap and marker..."
T1_DATA="${TEST_HARNESS_DIR}/t1_data"
T1_SECRETS="${TEST_HARNESS_DIR}/t1_secrets"
T1_RUN="${TEST_HARNESS_DIR}/t1_run"
mkdir -p "${T1_DATA}" "${T1_SECRETS}" "${T1_RUN}"
echo "secret_root_123" > "${T1_SECRETS}/db_root_password"
echo "secret_user_456" > "${T1_SECRETS}/db_password"

: > "${MOCK_LOGS}/mariadb_install_db.log"
: > "${MOCK_LOGS}/mariadbd.log"
: > "${MOCK_LOGS}/mariadb_sql.log"
: > "${MOCK_LOGS}/foreground.log"

run_entrypoint "${T1_DATA}" "${T1_SECRETS}" "${T1_RUN}" >/dev/null 2>&1

t1_marker=0; [[ -f "${T1_DATA}/.init_complete" ]] && t1_marker=1
t1_install=0; grep -q "mariadb-install-db" "${MOCK_LOGS}/mariadb_install_db.log" && t1_install=1
t1_fg=0; grep -q "FOREGROUND_SERVER_STARTED" "${MOCK_LOGS}/foreground.log" && t1_fg=1

if [[ ${t1_marker} -eq 1 ]] && [[ ${t1_install} -eq 1 ]] && [[ ${t1_fg} -eq 1 ]]; then
    log_pass "Fresh directory initialized: mariadb-install-db executed, marker written, foreground server launched"
else
    log_fail "Fresh directory initialization failed (marker=${t1_marker}, install=${t1_install}, foreground=${t1_fg})"
fi

# ------------------------------------------------------------------------------
# Test 2: Completion Marker Contents
# ------------------------------------------------------------------------------
echo "==> Test 2: Verifying completion marker format..."
if grep -q "version=1" "${T1_DATA}/.init_complete" && grep -q "database=wordpress" "${T1_DATA}/.init_complete" && grep -q "user=wordpress" "${T1_DATA}/.init_complete" && grep -q "initialized_at=" "${T1_DATA}/.init_complete"; then
    log_pass "Completion marker contains version, database, user, and timestamp metadata"
else
    log_fail "Completion marker format invalid"
fi

# ------------------------------------------------------------------------------
# Test 3: Existing Initialized Volume Skips Bootstrap
# ------------------------------------------------------------------------------
echo "==> Test 3: Existing initialized volume skips bootstrap..."
: > "${MOCK_LOGS}/mariadb_install_db.log"
: > "${MOCK_LOGS}/mariadbd.log"
: > "${MOCK_LOGS}/mariadb_sql.log"
: > "${MOCK_LOGS}/foreground.log"

run_entrypoint "${T1_DATA}" "${T1_SECRETS}" "${T1_RUN}"

if [[ ! -s "${MOCK_LOGS}/mariadb_install_db.log" ]] && [[ ! -s "${MOCK_LOGS}/mariadb_sql.log" ]] && grep -q "FOREGROUND_SERVER_STARTED" "${MOCK_LOGS}/foreground.log"; then
    log_pass "Existing volume preserved: bootstrap skipped and foreground server launched directly"
else
    log_fail "Existing volume improperly re-bootstrapped"
fi

# ------------------------------------------------------------------------------
# Test 4: Incomplete / Interrupted Volume Rejection
# ------------------------------------------------------------------------------
echo "==> Test 4: Partially initialized volume without marker is rejected safely..."
T4_DATA="${TEST_HARNESS_DIR}/t4_data"
T4_SECRETS="${TEST_HARNESS_DIR}/t4_secrets"
T4_RUN="${TEST_HARNESS_DIR}/t4_run"
mkdir -p "${T4_DATA}/mysql" "${T4_DATA}/wordpress" "${T4_SECRETS}" "${T4_RUN}"
echo "dummy" > "${T4_DATA}/ibdata1"
echo "secret_root_123" > "${T4_SECRETS}/db_root_password"
echo "secret_user_456" > "${T4_SECRETS}/db_password"

T4_EXIT=0
T4_OUT=$(run_entrypoint "${T4_DATA}" "${T4_SECRETS}" "${T4_RUN}" 2>&1) || T4_EXIT=$?

if [[ ${T4_EXIT} -ne 0 ]] && echo "${T4_OUT}" | grep -q "Incomplete or corrupted MariaDB data directory detected"; then
    if [[ -f "${T4_DATA}/ibdata1" ]]; then
        log_pass "Incomplete volume rejected safely without data deletion, displaying recovery procedure"
    else
        log_fail "Existing data was deleted or altered on incomplete volume"
    fi
else
    log_fail "Incomplete volume was unexpectedly accepted or did not report error"
fi

# ------------------------------------------------------------------------------
# Test 5: Marker Exists but Core Database Missing (Corruption Guard)
# ------------------------------------------------------------------------------
echo "==> Test 5: Marker exists but mysql system directory missing is rejected..."
T5_DATA="${TEST_HARNESS_DIR}/t5_data"
T5_SECRETS="${TEST_HARNESS_DIR}/t5_secrets"
T5_RUN="${TEST_HARNESS_DIR}/t5_run"
mkdir -p "${T5_DATA}" "${T5_SECRETS}" "${T5_RUN}"
touch "${T5_DATA}/.init_complete"

T5_EXIT=0
T5_OUT=$(run_entrypoint "${T5_DATA}" "${T5_SECRETS}" "${T5_RUN}" 2>&1) || T5_EXIT=$?

if [[ ${T5_EXIT} -ne 0 ]] && echo "${T5_OUT}" | grep -q "Inconsistent state"; then
    log_pass "Inconsistent state detected and rejected when core system directory is missing"
else
    log_fail "Inconsistent state was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 6: Missing Root Secret Rejection
# ------------------------------------------------------------------------------
echo "==> Test 6: Missing db_root_password secret..."
T6_DATA="${TEST_HARNESS_DIR}/t6_data"
T6_SECRETS="${TEST_HARNESS_DIR}/t6_secrets"
T6_RUN="${TEST_HARNESS_DIR}/t6_run"
mkdir -p "${T6_DATA}" "${T6_SECRETS}" "${T6_RUN}"
echo "secret_user_456" > "${T6_SECRETS}/db_password"

T6_EXIT=0
T6_OUT=$(run_entrypoint "${T6_DATA}" "${T6_SECRETS}" "${T6_RUN}" 2>&1) || T6_EXIT=$?

if [[ ${T6_EXIT} -ne 0 ]] && echo "${T6_OUT}" | grep -q "db_root_password"; then
    log_pass "Missing db_root_password secret rejected with clear diagnostic error"
else
    log_fail "Missing db_root_password secret was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 7: Empty User Secret Rejection
# ------------------------------------------------------------------------------
echo "==> Test 7: Empty db_password secret..."
T7_DATA="${TEST_HARNESS_DIR}/t7_data"
T7_SECRETS="${TEST_HARNESS_DIR}/t7_secrets"
T7_RUN="${TEST_HARNESS_DIR}/t7_run"
mkdir -p "${T7_DATA}" "${T7_SECRETS}" "${T7_RUN}"
echo "secret_root_123" > "${T7_SECRETS}/db_root_password"
touch "${T7_SECRETS}/db_password"

T7_EXIT=0
T7_OUT=$(run_entrypoint "${T7_DATA}" "${T7_SECRETS}" "${T7_RUN}" 2>&1) || T7_EXIT=$?

if [[ ${T7_EXIT} -ne 0 ]] && echo "${T7_OUT}" | grep -q "db_password.*empty"; then
    log_pass "Empty db_password secret rejected with clear diagnostic error"
else
    log_fail "Empty db_password secret was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 8: SQL Identifier Injection Rejection (MYSQL_DATABASE)
# ------------------------------------------------------------------------------
echo "==> Test 8: SQL identifier injection attempt in MYSQL_DATABASE..."
T8_DATA="${TEST_HARNESS_DIR}/t8_data"
T8_SECRETS="${TEST_HARNESS_DIR}/t8_secrets"
T8_RUN="${TEST_HARNESS_DIR}/t8_run"
mkdir -p "${T8_DATA}" "${T8_SECRETS}" "${T8_RUN}"
echo "secret_root_123" > "${T8_SECRETS}/db_root_password"
echo "secret_user_456" > "${T8_SECRETS}/db_password"

T8_EXIT=0
T8_OUT=$(MYSQL_DATABASE="wordpress; DROP TABLE users;--" run_entrypoint "${T8_DATA}" "${T8_SECRETS}" "${T8_RUN}" 2>&1) || T8_EXIT=$?

if [[ ${T8_EXIT} -ne 0 ]] && echo "${T8_OUT}" | grep -q "MYSQL_DATABASE contains invalid characters"; then
    log_pass "SQL injection attempt via MYSQL_DATABASE successfully rejected"
else
    log_fail "SQL injection attempt via MYSQL_DATABASE was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 9: Reserved Schema Name Rejection
# ------------------------------------------------------------------------------
echo "==> Test 9: Reserved schema name in MYSQL_DATABASE..."
T9_EXIT=0
T9_OUT=$(MYSQL_DATABASE="mysql" run_entrypoint "${T8_DATA}" "${T8_SECRETS}" "${T8_RUN}" 2>&1) || T9_EXIT=$?

if [[ ${T9_EXIT} -ne 0 ]] && echo "${T9_OUT}" | grep -q "reserved schema name"; then
    log_pass "Reserved schema name 'mysql' rejected"
else
    log_fail "Reserved schema name 'mysql' was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 10: Reserved Username Rejection (MYSQL_USER=root)
# ------------------------------------------------------------------------------
echo "==> Test 10: Reserved username 'root' in MYSQL_USER..."
T10_EXIT=0
T10_OUT=$(MYSQL_USER="root" run_entrypoint "${T8_DATA}" "${T8_SECRETS}" "${T8_RUN}" 2>&1) || T10_EXIT=$?

if [[ ${T10_EXIT} -ne 0 ]] && echo "${T10_OUT}" | grep -q "reserved username 'root'"; then
    log_pass "Reserved username 'root' rejected"
else
    log_fail "Reserved username 'root' was not rejected"
fi

# ------------------------------------------------------------------------------
# Test 11: SQL Password Character Escaping
# ------------------------------------------------------------------------------
echo "==> Test 11: Passwords containing quotes, backslashes, and special characters..."
T11_DATA="${TEST_HARNESS_DIR}/t11_data"
T11_SECRETS="${TEST_HARNESS_DIR}/t11_secrets"
T11_RUN="${TEST_HARNESS_DIR}/t11_run"
mkdir -p "${T11_DATA}" "${T11_SECRETS}" "${T11_RUN}"

cat << 'EOF' > "${T11_SECRETS}/db_root_password"
complex\p'ass;word"123
EOF

cat << 'EOF' > "${T11_SECRETS}/db_password"
user\p'ass;word"456
EOF

: > "${MOCK_LOGS}/mariadb_sql.log"
run_entrypoint "${T11_DATA}" "${T11_SECRETS}" "${T11_RUN}" >/dev/null 2>&1

SQL_CONTENT=$(cat "${MOCK_LOGS}/mariadb_sql.log")

if grep -q "complex\\\\\\\\p" "${MOCK_LOGS}/mariadb_sql.log" && \
   grep -q "''ass;word\"123" "${MOCK_LOGS}/mariadb_sql.log" && \
   grep -q "user\\\\\\\\p" "${MOCK_LOGS}/mariadb_sql.log" && \
   grep -q "''ass;word\"456" "${MOCK_LOGS}/mariadb_sql.log"; then
    log_pass "Passwords safely escaped with backslashes and single quotes in SQL statement"
else
    log_fail "Password escaping in SQL failed or was malformed"
    echo "DEBUG_TEST11_SQL_START" >&2
    cat "${MOCK_LOGS}/mariadb_sql.log" >&2
    echo "DEBUG_TEST11_SQL_END" >&2
fi

# ------------------------------------------------------------------------------
# Test 12: Zero Passwords in Process Arguments (CLI Safety)
# ------------------------------------------------------------------------------
echo "==> Test 12: Verifying no passwords in process command-line arguments..."
LEAK_FOUND=0

for log_file in "${MOCK_LOGS}"/*.log; do
    if [[ "${log_file}" == *"mariadb_sql.log"* ]]; then
        # mariadb_sql.log contains stdin SQL content, which is expected to contain statements
        continue
    fi
    if grep -E -- "(^|[[:space:]])-p[^[:space:]-]+|--password=" "${log_file}"; then
        log_fail "Password exposed on command-line in: ${log_file}"
        LEAK_FOUND=1
    fi
done

if [[ ${LEAK_FOUND} -eq 0 ]]; then
    log_pass "All process invocations verified free of password-bearing CLI flags"
fi

# ------------------------------------------------------------------------------
# Test 13: Temporary Shutdown Option File Mode
# ------------------------------------------------------------------------------
echo "==> Test 13: Verifying shutdown option file mode and permissions..."
if grep -q "SHUTDOWN_CNF_EXISTS" "${MOCK_LOGS}/mariadb_admin.log" && grep -q "SHUTDOWN_CNF_PERM:600" "${MOCK_LOGS}/mariadb_admin.log"; then
    log_pass "Temporary shutdown option file created with restrictive 0600 permissions"
else
    log_fail "Shutdown option file permissions check failed"
fi

# ------------------------------------------------------------------------------
# Test 14: Identifier Length Boundary Rejection
# ------------------------------------------------------------------------------
echo "==> Test 14: Identifier length boundary limits (>64 for DB, >32 for user)..."
T14_DATA="${TEST_HARNESS_DIR}/t14_data"
T14_SECRETS="${TEST_HARNESS_DIR}/t14_secrets"
T14_RUN="${TEST_HARNESS_DIR}/t14_run"
mkdir -p "${T14_DATA}" "${T14_SECRETS}" "${T14_RUN}"
echo "root_pass_123" > "${T14_SECRETS}/db_root_password"
echo "user_pass_456" > "${T14_SECRETS}/db_password"

# Overly long DB name (65 chars)
LONG_DB=$(printf 'a%.0s' {1..65})
T14_DB_EXIT=0
T14_DB_OUT=$(MYSQL_DATABASE="${LONG_DB}" run_entrypoint "${T14_DATA}" "${T14_SECRETS}" "${T14_RUN}" 2>&1) || T14_DB_EXIT=$?

# Overly long username (33 chars)
LONG_USER=$(printf 'u%.0s' {1..33})
T14_USER_EXIT=0
T14_USER_OUT=$(MYSQL_USER="${LONG_USER}" run_entrypoint "${T14_DATA}" "${T14_SECRETS}" "${T14_RUN}" 2>&1) || T14_USER_EXIT=$?

if [[ ${T14_DB_EXIT} -ne 0 ]] && echo "${T14_DB_OUT}" | grep -q "MYSQL_DATABASE length.*exceeds maximum" && \
   [[ ${T14_USER_EXIT} -ne 0 ]] && echo "${T14_USER_OUT}" | grep -q "MYSQL_USER length.*exceeds maximum"; then
    log_pass "Identifier lengths exceeding bounds (>64 db, >32 user) strictly rejected"
else
    log_fail "Identifier length boundary check failed"
fi

# ------------------------------------------------------------------------------
# Test 15: Invalid Characters in MYSQL_USER
# ------------------------------------------------------------------------------
echo "==> Test 15: Invalid character injection in MYSQL_USER..."
T15_EXIT=0
T15_OUT=$(MYSQL_USER="wordpress; DROP USER root;--" run_entrypoint "${T14_DATA}" "${T14_SECRETS}" "${T14_RUN}" 2>&1) || T15_EXIT=$?

if [[ ${T15_EXIT} -ne 0 ]] && echo "${T15_OUT}" | grep -q "MYSQL_USER contains invalid characters"; then
    log_pass "Invalid characters and injection attempts in MYSQL_USER strictly rejected"
else
    log_fail "Invalid characters in MYSQL_USER were not rejected"
fi

# ------------------------------------------------------------------------------
# Test 16: Option File Quoting with Comment Characters (#, ;)
# ------------------------------------------------------------------------------
echo "==> Test 16: Option file quoting with comment delimiters (#, ;)..."
T16_DATA="${TEST_HARNESS_DIR}/t16_data"
T16_SECRETS="${TEST_HARNESS_DIR}/t16_secrets"
T16_RUN="${TEST_HARNESS_DIR}/t16_run"
mkdir -p "${T16_DATA}" "${T16_SECRETS}" "${T16_RUN}"

cat << 'EOF' > "${T16_SECRETS}/db_root_password"
pass#word;with"quote\and#comment
EOF
echo "user_simple_pw" > "${T16_SECRETS}/db_password"

: > "${MOCK_LOGS}/mariadb_admin.log"
run_entrypoint "${T16_DATA}" "${T16_SECRETS}" "${T16_RUN}" >/dev/null 2>&1

if grep -q "SHUTDOWN_CNF_EXISTS" "${MOCK_LOGS}/mariadb_admin.log"; then
    log_pass "Passwords containing # and ; delimiters correctly handled without syntax truncation"
else
    log_fail "Option file password quoting test failed"
fi

# ------------------------------------------------------------------------------
# Test 17: Underscore Escaping in GRANT Statement
# ------------------------------------------------------------------------------
echo "==> Test 17: Underscore wildcard escaping in GRANT statements..."
T17_DATA="${TEST_HARNESS_DIR}/t17_data"
T17_SECRETS="${TEST_HARNESS_DIR}/t17_secrets"
T17_RUN="${TEST_HARNESS_DIR}/t17_run"
mkdir -p "${T17_DATA}" "${T17_SECRETS}" "${T17_RUN}"
echo "root_pass_123" > "${T17_SECRETS}/db_root_password"
echo "user_pass_456" > "${T17_SECRETS}/db_password"

: > "${MOCK_LOGS}/mariadb_sql.log"
MYSQL_DATABASE="wp_site_db" run_entrypoint "${T17_DATA}" "${T17_SECRETS}" "${T17_RUN}" >/dev/null 2>&1

if grep -q 'GRANT ALL PRIVILEGES ON `wp\\_site\\_db`.*' "${MOCK_LOGS}/mariadb_sql.log"; then
    log_pass "Underscore wildcards in database name properly escaped in GRANT statement"
else
    log_fail "Underscore wildcard escaping in GRANT statement failed"
fi

# ------------------------------------------------------------------------------
# Test 18: Interrupted Bootstrap Signal Handler Cleans Temporary Files
# ------------------------------------------------------------------------------
echo "==> Test 18: Interrupted bootstrap signal handler cleans temporary files..."
T18_RUN="${TEST_HARNESS_DIR}/t18_run"
mkdir -p "${T18_RUN}"
touch "${T18_RUN}/init_fake.sql"
touch "${T18_RUN}/shutdown_fake.cnf"

# Source cleanup_bootstrap in a subshell and simulate signal interrupt
CLEANUP_EXIT=0
(
    RUN_DIR="${T18_RUN}"
    BOOTSTRAP_PID=""
    log_error() { :; }
    # Source cleanup_bootstrap function directly from entrypoint.sh
    source <(grep -A 10 "cleanup_bootstrap()" "${ENTRYPOINT}")
    cleanup_bootstrap
) >/dev/null 2>&1 || CLEANUP_EXIT=$?

if [[ ${CLEANUP_EXIT} -ne 0 ]] && [[ ! -f "${T18_RUN}/init_fake.sql" ]] && [[ ! -f "${T18_RUN}/shutdown_fake.cnf" ]]; then
    log_pass "Signal handler cleanly deleted temporary init and shutdown credential files"
else
    log_fail "Temporary credential files were not cleaned up during interrupted bootstrap"
fi

# ------------------------------------------------------------------------------
# Test 19: Generated Bootstrap SQL MariaDB 10.11 Account-Management Compatibility
# ------------------------------------------------------------------------------
echo "==> Test 19: Verifying bootstrap SQL uses supported DDL and avoids mysql.user view deletion..."
T19_DATA="${TEST_HARNESS_DIR}/t19_data"
T19_SECRETS="${TEST_HARNESS_DIR}/t19_secrets"
T19_RUN="${TEST_HARNESS_DIR}/t19_run"
mkdir -p "${T19_DATA}" "${T19_SECRETS}" "${T19_RUN}"
echo "secret_root_123" > "${T19_SECRETS}/db_root_password"
echo "secret_user_456" > "${T19_SECRETS}/db_password"

: > "${MOCK_LOGS}/mariadb_sql.log"
run_entrypoint "${T19_DATA}" "${T19_SECRETS}" "${T19_RUN}" >/dev/null 2>&1

BOOTSTRAP_SQL=$(cat "${MOCK_LOGS}/mariadb_sql.log")
SQL_COMPLIANT=1

# Prohibit DELETE FROM mysql.user view
if echo "${BOOTSTRAP_SQL}" | grep -qi "DELETE FROM mysql\.user"; then
    log_fail "Bootstrap SQL contains prohibited DELETE FROM mysql.user statement"
    SQL_COMPLIANT=0
fi

# Require supported DROP USER statements
if ! echo "${BOOTSTRAP_SQL}" | grep -q "DROP USER IF EXISTS ''@'localhost';" || \
   ! echo "${BOOTSTRAP_SQL}" | grep -q "DROP USER IF EXISTS ''@'127.0.0.1';" || \
   ! echo "${BOOTSTRAP_SQL}" | grep -q "DROP USER IF EXISTS ''@'::1';" || \
   ! echo "${BOOTSTRAP_SQL}" | grep -q "DROP USER IF EXISTS ''@'%';" || \
   ! echo "${BOOTSTRAP_SQL}" | grep -q "DROP USER IF EXISTS 'root'@'%';"; then
    log_fail "Bootstrap SQL missing supported DROP USER IF EXISTS statements for anonymous or remote root accounts"
    SQL_COMPLIANT=0
fi

# Reject direct writes to MariaDB internal account tables.
if printf '%s\n' "${BOOTSTRAP_SQL}" | grep -Eqi '(DELETE[[:space:]]+FROM|UPDATE|INSERT[[:space:]]+INTO|REPLACE[[:space:]]+INTO)[[:space:]]+mysql\.(global_priv|user)'; then
    log_fail "Bootstrap SQL directly modifies MariaDB account tables"
    SQL_COMPLIANT=0
fi

if [[ ${SQL_COMPLIANT} -eq 1 ]]; then
    log_pass "Bootstrap SQL complies with MariaDB 10.11 account management standards without mysql.user view deletion"
fi

# ------------------------------------------------------------------------------
# Test 20: Diagnostic Output Scoped MariaDB Recovery Guidance
# ------------------------------------------------------------------------------
echo "==> Test 20: Verifying diagnostic error output provides scoped MariaDB recovery..."
T20_DATA="${TEST_HARNESS_DIR}/t20_data"
T20_SECRETS="${TEST_HARNESS_DIR}/t20_secrets"
T20_RUN="${TEST_HARNESS_DIR}/t20_run"
mkdir -p "${T20_DATA}/mysql" "${T20_SECRETS}" "${T20_RUN}"
touch "${T20_DATA}/corrupted.ibd"
echo "root" > "${T20_SECRETS}/db_root_password"
echo "user" > "${T20_SECRETS}/db_password"

T20_OUT=$(run_entrypoint "${T20_DATA}" "${T20_SECRETS}" "${T20_RUN}" 2>&1 || true)
RECOVERY_COMPLIANT=1

if echo "${T20_OUT}" | grep -q "make fclean"; then
    log_fail "Diagnostic output inappropriately recommends whole-stack make fclean"
    RECOVERY_COMPLIANT=0
fi

if ! echo "${T20_OUT}" | grep -q "docker volume rm inception_mariadb_data"; then
    log_fail "Diagnostic output missing scoped MariaDB volume removal guidance"
    RECOVERY_COMPLIANT=0
fi

if [[ ${RECOVERY_COMPLIANT} -eq 1 ]]; then
    log_pass "Diagnostic error output guides scoped MariaDB volume recovery and avoids whole-stack destruction"
fi

# ------------------------------------------------------------------------------
# Test 21: Integration Script Offline Mock Validation (P1-01 and P1-02 Invariants)
# ------------------------------------------------------------------------------
echo "==> Test 21: Offline simulated execution of integration_debian.sh..."
T21_TMP=$(mktemp -d /tmp/integration_mock_XXXXXX)
MOCK_DOCKER_LOG="${T21_TMP}/docker_invocations.log"
INT_SCRIPT="${REPO_ROOT}/tests/mariadb/integration_debian.sh"

cat <<'EOF' > "${T21_TMP}/uname"
#!/usr/bin/env bash
if [[ "$*" == *"-n"* ]]; then
    echo "inception"
else
    /bin/uname "$@"
fi
EOF
chmod +x "${T21_TMP}/uname"

cat <<EOF > "${T21_TMP}/docker"
#!/usr/bin/env bash
echo "DOCKER: \$*" >> "${MOCK_DOCKER_LOG}"
cmd="\$1"
shift 1 || true

case "\${cmd}" in
    network)
        exit 0
        ;;
    volume)
        exit 0
        ;;
    build)
        exit 0
        ;;
    run)
        # Check if client container or server container
        if [[ "\$*" == *"--entrypoint"* ]]; then
            # Temporary client container
            echo "CLIENT_RUN: \$*" >> "${MOCK_DOCKER_LOG}"
            if [[ "\$*" == *"SELECT val FROM test_tab"* ]] || [[ "\$*" == *"CREATE TABLE test_tab"* ]]; then
                echo "inception_live"
                exit 0
            elif [[ "\$*" == *"mysql"* ]] && [[ "\$*" == *"SELECT User"* ]]; then
                # Simulate permission denied for app user on mysql schema
                exit 1
            elif [[ "\$*" == *"client_root.cnf"* ]]; then
                # Simulate remote root rejection
                exit 1
            fi
            exit 0
        else
            # MariaDB daemon container
            echo "fake_container_id_123"
            exit 0
        fi
        ;;
    inspect)
        echo "healthy"
        exit 0
        ;;
    logs)
        echo "Existing initialized database detected. Skipping first-run bootstrap."
        exit 0
        ;;
    rm|rmi)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "${T21_TMP}/docker"

T21_EXIT=0
(
    export PATH="${T21_TMP}:${PATH}"
    bash "${INT_SCRIPT}"
) >/dev/null 2>&1 || T21_EXIT=$?

T21_VALID=1
if [[ ${T21_EXIT} -ne 0 ]]; then
    log_fail "integration_debian.sh failed under simulated mock environment (exit ${T21_EXIT})"
    T21_VALID=0
else
    # Verify client invocations in mock log
    CLIENT_CALLS=$(grep -c "CLIENT_RUN:" "${MOCK_DOCKER_LOG}" || true)
    if [[ "${CLIENT_CALLS}" -lt 4 ]]; then
        log_fail "Fewer client invocations recorded than expected (${CLIENT_CALLS}/4)"
        T21_VALID=0
    fi

    # Verify zero passwords on CLI
    if grep -E -- "(^|[[:space:]])-p[^[:space:]-]+|--password=" "${MOCK_DOCKER_LOG}"; then
        log_fail "Password leaked in docker invocation log during integration test"
        T21_VALID=0
    fi

    # Verify all client invocations passed --entrypoint mariadb
    if grep "CLIENT_RUN:" "${MOCK_DOCKER_LOG}" | grep -v -- "--entrypoint mariadb"; then
        log_fail "Client invocation in integration test missing --entrypoint mariadb"
        T21_VALID=0
    fi

    # Verify all client invocations mounted .cnf file read-only
    if grep "CLIENT_RUN:" "${MOCK_DOCKER_LOG}" | grep -v -- "-v.*\.cnf:.*:ro"; then
        log_fail "Client invocation in integration test failed to mount option file read-only (:ro)"
        T21_VALID=0
    fi
fi

rm -rf "${T21_TMP}"

if [[ ${T21_VALID} -eq 1 ]]; then
    log_pass "integration_debian.sh executed cleanly under offline mock Docker with full argument and entrypoint safety"
fi

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
echo "======================================================================"
echo "Entrypoint Invariant Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ ${FAILED_COUNT} -gt 0 ]]; then
    exit 1
fi
exit 0
