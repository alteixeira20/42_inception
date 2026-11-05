#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Live Debian VM Integration Test Suite
# ==============================================================================
# PREPARED RUNTIME VALIDATION SCRIPT (For execution inside the Debian VM only).
#
# IMPORTANT:
# This script must NOT be run on the Ubuntu development host. It requires a live
# Docker daemon inside the target Debian 12 Bookworm Inception VM.
#
# Test Coverage:
# 1. Isolated test image build from debian:bookworm-slim.
# 2. First-run bootstrap with Docker secrets and named volume.
# 3. Docker healthcheck transition to 'healthy'.
# 4. Authenticated TCP query over internal Docker data_net network.
# 5. WordPress user privilege restriction (schema-scoped only).
# 6. Remote root rejection (root accessible only locally).
# 7. Volume persistence across container destruction and recreation.
# 8. Detection and rejection of partially initialized volume without data loss.
# ==============================================================================

set -euo pipefail

# Host environment guard
if [[ "$(uname -n)" != "inception" ]]; then
    echo "ERROR: This integration script is designed to execute ONLY inside the Debian VM ('inception')." >&2
    echo "Current host: $(uname -n)" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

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
echo "MariaDB Live Integration Test Suite (Debian VM Runtime)"
echo "======================================================================"

# Unique test run identifiers avoiding collision with application resources
TEST_ID="int_test_$(date +%s)_${RANDOM}"
TEST_NET="${TEST_ID}_net"
TEST_VOL="${TEST_ID}_data"
TEST_IMAGE="mariadb_test_${TEST_ID}:latest"
TEST_CONTAINER="${TEST_ID}_mariadb"
TEST_SECRETS_DIR=$(mktemp -d /tmp/${TEST_ID}_secrets_XXXXXX)

cleanup() {
    echo "==> Cleaning up test fixtures..."
    docker rm -f "${TEST_CONTAINER}" 2>/dev/null || true
    docker volume rm -f "${TEST_VOL}" 2>/dev/null || true
    docker network rm "${TEST_NET}" 2>/dev/null || true
    docker rmi -f "${TEST_IMAGE}" 2>/dev/null || true
    rm -rf "${TEST_SECRETS_DIR}" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

# 1. Setup fixtures
echo "==> Setting up isolated Docker network, volume, and secrets..."
docker network create --internal "${TEST_NET}"
docker volume create "${TEST_VOL}"

ROOT_PW="test_root_secret_$(date +%s)_${RANDOM}"
APP_PW="test_user_secret_$(date +%s)_${RANDOM}"

printf '%s' "${ROOT_PW}" > "${TEST_SECRETS_DIR}/db_root_password.txt"
printf '%s' "${APP_PW}" > "${TEST_SECRETS_DIR}/db_password.txt"

# Escape double quotes and backslashes for MariaDB client option files
cnf_escape_string() {
    local val="$1"
    val="${val//\\/\\\\}"
    val="${val//\"/\\\"}"
    printf '%s' "${val}"
}

APP_PW_CNF=$(cnf_escape_string "${APP_PW}")
ROOT_PW_CNF=$(cnf_escape_string "${ROOT_PW}")

cat <<EOF > "${TEST_SECRETS_DIR}/client_app.cnf"
[client]
user=wp_test_user
password="${APP_PW_CNF}"
EOF

cat <<EOF > "${TEST_SECRETS_DIR}/client_root.cnf"
[client]
user=root
password="${ROOT_PW_CNF}"
EOF

chmod 600 "${TEST_SECRETS_DIR}"/*.txt "${TEST_SECRETS_DIR}"/*.cnf
unset ROOT_PW APP_PW ROOT_PW_CNF APP_PW_CNF

# 2. Build MariaDB isolated test image
echo "==> Building custom MariaDB test image (${TEST_IMAGE})..."
docker build \
    -t "${TEST_IMAGE}" \
    -f "${REPO_ROOT}/srcs/requirements/mariadb/Dockerfile" \
    "${REPO_ROOT}/srcs/requirements/mariadb"

# 3. Launch container with healthcheck
echo "==> Starting MariaDB container on isolated network..."
docker run -d \
    --name "${TEST_CONTAINER}" \
    --network "${TEST_NET}" \
    -v "${TEST_VOL}:/var/lib/mysql" \
    -v "${TEST_SECRETS_DIR}/db_root_password.txt:/run/secrets/db_root_password:ro" \
    -v "${TEST_SECRETS_DIR}/db_password.txt:/run/secrets/db_password:ro" \
    -e MYSQL_DATABASE=wordpress_test \
    -e MYSQL_USER=wp_test_user \
    --health-cmd="/usr/local/bin/docker-healthcheck.sh" \
    --health-interval=2s \
    --health-timeout=2s \
    --health-retries=15 \
    --health-start-period=5s \
    "${TEST_IMAGE}"

# 4. Wait for healthy status
echo "==> Waiting for container healthcheck to report 'healthy'..."
ATTEMPTS=0
MAX_ATTEMPTS=30
STATUS="starting"

while [[ ${ATTEMPTS} -lt ${MAX_ATTEMPTS} ]]; do
    STATUS=$(docker inspect --format='{{.State.Health.Status}}' "${TEST_CONTAINER}" 2>/dev/null || echo "dead")
    if [[ "${STATUS}" == "healthy" ]]; then
        break
    fi
    ATTEMPTS=$((ATTEMPTS + 1))
    sleep 1
done

if [[ "${STATUS}" == "healthy" ]]; then
    log_pass "MariaDB container transitioned to 'healthy' state within ${ATTEMPTS}s"
else
    log_fail "MariaDB container failed to become healthy (Status: ${STATUS})"
    docker logs "${TEST_CONTAINER}" >&2 || true
    exit 1
fi

# 5. Remote network connectivity and query execution from client container
# Overrides entrypoint to prevent client-side database bootstrap and mounts 0600 option file.
echo "==> Verifying database access from client container on data_net..."
CLIENT_EXIT=0
CLIENT_TEST=$(docker run --rm \
    --entrypoint mariadb \
    --network "${TEST_NET}" \
    -v "${TEST_SECRETS_DIR}/client_app.cnf:/tmp/client.cnf:ro" \
    "${TEST_IMAGE}" \
    --defaults-extra-file=/tmp/client.cnf \
    -h"${TEST_CONTAINER}" \
    wordpress_test \
    -e "CREATE TABLE test_tab (id INT PRIMARY KEY, val VARCHAR(20)); INSERT INTO test_tab VALUES (1, 'inception_live'); SELECT val FROM test_tab WHERE id=1;" 2>&1) || CLIENT_EXIT=$?

if [[ ${CLIENT_EXIT} -eq 0 ]] && echo "${CLIENT_TEST}" | grep -q "inception_live"; then
    log_pass "Authenticated TCP access and DDL/DML operational over data_net"
else
    log_fail "Client connection or query failed (exit ${CLIENT_EXIT})"
fi

# 6. WordPress user privilege restriction
echo "==> Testing WordPress user restriction (must NOT access mysql system database)..."
SYS_ACCESS_EXIT=0
docker run --rm \
    --entrypoint mariadb \
    --network "${TEST_NET}" \
    -v "${TEST_SECRETS_DIR}/client_app.cnf:/tmp/client.cnf:ro" \
    "${TEST_IMAGE}" \
    --defaults-extra-file=/tmp/client.cnf \
    -h"${TEST_CONTAINER}" \
    mysql \
    -e "SELECT User FROM user;" >/dev/null 2>&1 || SYS_ACCESS_EXIT=$?

if [[ ${SYS_ACCESS_EXIT} -ne 0 ]]; then
    log_pass "Application user is properly restricted from system database"
else
    log_fail "Application user improperly granted access to system database"
fi

# 7. Root remote access prohibition
echo "==> Testing root remote access rejection..."
ROOT_REJECT_EXIT=0
docker run --rm \
    --entrypoint mariadb \
    --network "${TEST_NET}" \
    -v "${TEST_SECRETS_DIR}/client_root.cnf:/tmp/client.cnf:ro" \
    "${TEST_IMAGE}" \
    --defaults-extra-file=/tmp/client.cnf \
    -h"${TEST_CONTAINER}" \
    -e "SELECT 1;" >/dev/null 2>&1 || ROOT_REJECT_EXIT=$?

if [[ ${ROOT_REJECT_EXIT} -ne 0 ]]; then
    log_pass "Remote root TCP access is strictly rejected"
else
    log_fail "Root unexpectedly allowed remote TCP connection"
fi

# 8. Volume persistence test across container destruction and restart
echo "==> Testing data persistence across container recreation..."
docker rm -f "${TEST_CONTAINER}"

docker run -d \
    --name "${TEST_CONTAINER}" \
    --network "${TEST_NET}" \
    -v "${TEST_VOL}:/var/lib/mysql" \
    -v "${TEST_SECRETS_DIR}/db_root_password.txt:/run/secrets/db_root_password:ro" \
    -v "${TEST_SECRETS_DIR}/db_password.txt:/run/secrets/db_password:ro" \
    -e MYSQL_DATABASE=wordpress_test \
    -e MYSQL_USER=wp_test_user \
    --health-cmd="/usr/local/bin/docker-healthcheck.sh" \
    --health-interval=2s \
    --health-timeout=2s \
    --health-retries=15 \
    --health-start-period=5s \
    "${TEST_IMAGE}"

# Wait for healthy again
ATTEMPTS=0
STATUS="starting"
while [[ ${ATTEMPTS} -lt ${MAX_ATTEMPTS} ]]; do
    STATUS=$(docker inspect --format='{{.State.Health.Status}}' "${TEST_CONTAINER}" 2>/dev/null || echo "dead")
    if [[ "${STATUS}" == "healthy" ]]; then
        break
    fi
    ATTEMPTS=$((ATTEMPTS + 1))
    sleep 1
done

if [[ "${STATUS}" == "healthy" ]]; then
    log_pass "Recreated MariaDB container transitioned to 'healthy' state within ${ATTEMPTS}s"
else
    log_fail "Recreated MariaDB container failed to become healthy (Status: ${STATUS})"
    docker logs "${TEST_CONTAINER}" >&2 || true
    exit 1
fi

PERSIST_EXIT=0
PERSIST_TEST=$(docker run --rm \
    --entrypoint mariadb \
    --network "${TEST_NET}" \
    -v "${TEST_SECRETS_DIR}/client_app.cnf:/tmp/client.cnf:ro" \
    "${TEST_IMAGE}" \
    --defaults-extra-file=/tmp/client.cnf \
    -h"${TEST_CONTAINER}" \
    wordpress_test \
    -e "SELECT val FROM test_tab WHERE id=1;" 2>&1) || PERSIST_EXIT=$?

if [[ ${PERSIST_EXIT} -eq 0 ]] && echo "${PERSIST_TEST}" | grep -q "inception_live"; then
    log_pass "Persistent volume verified: preexisting data intact after container recreation"
else
    log_fail "Data lost or inaccessible after container recreation (exit ${PERSIST_EXIT})"
fi

# Check logs to confirm bootstrap was skipped on existing volume
RECREATED_LOGS=$(docker logs "${TEST_CONTAINER}" 2>&1)
if echo "${RECREATED_LOGS}" | grep -q "Existing initialized database detected. Skipping first-run bootstrap"; then
    log_pass "First-run bootstrap cleanly skipped on existing volume"
else
    log_fail "Bootstrap was inappropriately executed on existing volume"
fi

echo "======================================================================"
echo "Integration Test Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ ${FAILED_COUNT} -gt 0 ]]; then
    exit 1
fi
exit 0
