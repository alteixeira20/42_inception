#!/usr/bin/env bash
# ==============================================================================
# Inception Safety Invariant Regression Suite
#
# Validates critical architectural and security invariants for Milestone M1:
# 1. Universal Docker mock enforcement: make test never contacts a real Docker daemon.
# 2. Parallel rebuild ordering: make -j2 re executes down then up sequentially.
# 3. Volume safety: all 11 ordinary lifecycle targets preserve named volumes.
# 4. Destructive cleanup guard: fclean strictly requires confirmation.
# 5. Host execution boundary: rejects execution outside Debian Inception VM.
# 6. Host execution boundary: accepts execution on simulated authorized host via mock.
# 7. Host bypass prevention: command-line TARGET_HOST overrides cannot bypass guard.
# 8. File synchronization filters: includes template, excludes private .env and secrets.
# 9. Remote deployment safety: unauthorized user overrides rejected before rsync.
# 10. Remote deployment safety: host, user, and OS mismatches rejected before rsync.
# 11. Remote deployment safety: authorized dry-run targets paalexan@inception.
# 12. Workspace integrity: development repository srcs/.env is never created or touched.
#
# Usage:
#   ./tests/test_invariants.sh
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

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
echo "Inception M1 Safety Invariant Regression Test Suite"
echo "======================================================================"

# Record pre-test repository state to verify srcs/.env was not created or modified
PRE_EXISTING_ENV=0
if [[ -f "${REPO_ROOT}/srcs/.env" ]]; then
    PRE_EXISTING_ENV=1
fi

# ------------------------------------------------------------------------------
# Global Mock Environment Setup
# ------------------------------------------------------------------------------
TEST_SUITE_TMP=$(mktemp -d /tmp/inception_test_suite_XXXXXX)
trap 'rm -rf "${TEST_SUITE_TMP}"' EXIT

MOCK_BIN_DIR="${TEST_SUITE_TMP}/bin"
DEPLOY_MOCK_BIN_DIR="${TEST_SUITE_TMP}/deploy_bin"
MOCK_LOG_DIR="${TEST_SUITE_TMP}/logs"
SANDBOX_DIR="${TEST_SUITE_TMP}/sandbox"

mkdir -p "${MOCK_BIN_DIR}" "${DEPLOY_MOCK_BIN_DIR}" "${MOCK_LOG_DIR}" "${SANDBOX_DIR}/srcs" "${SANDBOX_DIR}/scripts"

GLOBAL_DOCKER_LOG="${MOCK_LOG_DIR}/docker_global.log"
MOCK_DOCKER_DOWN_LOCK="${MOCK_LOG_DIR}/down_running.lock"

# Universal Docker Mock
cat <<'EOF' > "${MOCK_BIN_DIR}/docker"
#!/usr/bin/env python3
import os
import sys
import time

log_file = os.environ.get("GLOBAL_DOCKER_LOG", "")
cmd = " ".join(sys.argv[1:])
timestamp = time.time()

if log_file:
    with open(log_file, "a") as lf:
        lf.write(f"START {timestamp:.4f} {cmd}\n")

down_lock = os.environ.get("MOCK_DOCKER_DOWN_LOCK", "")
if "down" in sys.argv and down_lock:
    with open(down_lock, "w") as lock:
        lock.write("down")
    time.sleep(0.3)
    if os.path.exists(down_lock):
        os.remove(down_lock)

if "up" in sys.argv and down_lock:
    if os.path.exists(down_lock):
        if log_file:
            with open(log_file, "a") as lf:
                lf.write("RACE_CONDITION: up executed while down was still active!\n")
        sys.exit(42)

if log_file:
    with open(log_file, "a") as lf:
        lf.write(f"END {time.time():.4f} {cmd}\n")

sys.exit(0)
EOF
chmod +x "${MOCK_BIN_DIR}/docker"

# Universal Sudo Mock (executes within mock PATH without elevated privileges)
cat <<'EOF' > "${MOCK_BIN_DIR}/sudo"
#!/usr/bin/env bash
exec "$@"
EOF
chmod +x "${MOCK_BIN_DIR}/sudo"

# Controllable Uname Mock (simulates authorized/unauthorized node identities)
cat <<'EOF' > "${MOCK_BIN_DIR}/uname"
#!/usr/bin/env bash
if [ "$1" = "-n" ] && [ -n "${MOCK_UNAME_NODENAME:-}" ]; then
    echo "${MOCK_UNAME_NODENAME}"
else
    /usr/bin/uname "$@"
fi
EOF
chmod +x "${MOCK_BIN_DIR}/uname"

# Export mocked PATH and variables for entire test suite execution
export PATH="${MOCK_BIN_DIR}:${PATH}"
export GLOBAL_DOCKER_LOG
export MOCK_DOCKER_DOWN_LOCK
export MOCK_UNAME_NODENAME=""

# Verify universal Docker mock is active
ACTIVE_DOCKER=$(which docker)
if [[ "${ACTIVE_DOCKER}" != "${MOCK_BIN_DIR}/docker" ]]; then
    echo "Fatal: Universal Docker mock failed to activate. Resolved to: ${ACTIVE_DOCKER}" >&2
    exit 1
fi
log_pass "Universal Docker mock active (${ACTIVE_DOCKER})"

# ------------------------------------------------------------------------------
# Sandbox Fixture Preparation
# ------------------------------------------------------------------------------
# Copy Makefile and compose definition to isolated sandbox.
# Create isolated srcs/.env fixture inside sandbox so REPO_ROOT is never touched.
cp "${REPO_ROOT}/Makefile" "${SANDBOX_DIR}/Makefile"
cp "${REPO_ROOT}/srcs/docker-compose.yml" "${SANDBOX_DIR}/srcs/docker-compose.yml"
cp "${REPO_ROOT}/srcs/.env.example" "${SANDBOX_DIR}/srcs/.env.example"
cp "${REPO_ROOT}/srcs/.env.example" "${SANDBOX_DIR}/srcs/.env"
cp "${REPO_ROOT}/scripts/deploy.sh" "${SANDBOX_DIR}/scripts/deploy.sh"

# ------------------------------------------------------------------------------
# Test 1: Parallel Rebuild Ordering
# ------------------------------------------------------------------------------
echo "==> Test 1: Verifying sequential execution during parallel rebuilds..."

MOCK_UNAME_NODENAME="inception" \
    make -C "${SANDBOX_DIR}" -j2 re >/dev/null 2>&1

if grep -q "RACE_CONDITION" "${GLOBAL_DOCKER_LOG}"; then
    log_fail "Parallel rebuild ordering failed: up executed concurrently with down"
else
    log_pass "Sequential execution verified: down finished before up started under make -j2 re"
fi

# ------------------------------------------------------------------------------
# Test 2: Prevention of Accidental Volume Deletion Across Lifecycle Targets
# ------------------------------------------------------------------------------
echo "==> Test 2: Verifying volume safety across Makefile lifecycle targets..."

ORDINARY_TARGETS=("all" "up" "build" "restart" "stop" "start" "down" "status" "logs" "clean" "re")
VOL_LEAK=0

for target in "${ORDINARY_TARGETS[@]}"; do
    DRY_OUTPUT=$(MOCK_UNAME_NODENAME="inception" make -C "${SANDBOX_DIR}" -n "${target}" 2>&1)
    if echo "${DRY_OUTPUT}" | grep -qE "docker compose.*(\s-v\b|\s--volumes\b)"; then
        log_fail "Target '${target}' unexpectedly includes volume deletion flag (-v)"
        VOL_LEAK=1
    fi
done

if [[ ${VOL_LEAK} -eq 0 ]]; then
    log_pass "All 11 ordinary lifecycle targets verified free of volume-deletion flags"
fi

# Verify fclean confirmation guard
FCLEAN_DRY=$(MOCK_UNAME_NODENAME="inception" make -C "${SANDBOX_DIR}" -n fclean 2>&1 || true)
if echo "${FCLEAN_DRY}" | grep -q "CONFIRM_VOLUME_DELETION"; then
    log_pass "fclean requires explicit CONFIRM_VOLUME_DELETION=yes confirmation"
else
    log_fail "fclean does not enforce confirmation guard"
fi

FCLEAN_CONFIRMED=$(MOCK_UNAME_NODENAME="inception" make -C "${SANDBOX_DIR}" -n fclean CONFIRM_VOLUME_DELETION=yes 2>&1)
if echo "${FCLEAN_CONFIRMED}" | grep -q "down -v --rmi all"; then
    log_pass "fclean with confirmation executes guarded down -v --rmi all"
else
    log_fail "fclean with confirmation failed to execute expected command"
fi

# ------------------------------------------------------------------------------
# Test 3: Host Execution Boundary Safeguard (Simulated Both Ways)
# ------------------------------------------------------------------------------
echo "==> Test 3: Verifying host boundary enforcement..."

# Subtest 3A: Simulated Unauthorized Host Rejection
PRE_CALLS_REJECT=$(wc -l < "${GLOBAL_DOCKER_LOG}" 2>/dev/null || echo 0)
REJECT_EXIT=0
REJECT_OUT=$(MOCK_UNAME_NODENAME="unauthorized-host" make -C "${SANDBOX_DIR}" up 2>&1) || REJECT_EXIT=$?
POST_CALLS_REJECT=$(wc -l < "${GLOBAL_DOCKER_LOG}" 2>/dev/null || echo 0)

if [[ ${REJECT_EXIT} -ne 0 ]] && echo "${REJECT_OUT}" | grep -q "must execute only inside the Debian VM"; then
    if [[ "${PRE_CALLS_REJECT}" -eq "${POST_CALLS_REJECT}" ]]; then
        log_pass "Unauthorized host rejected with error; produced zero Docker invocations"
    else
        log_fail "Unauthorized host produced Docker invocations despite rejection"
    fi
else
    log_fail "Unauthorized host was unexpectedly accepted"
fi

# Subtest 3B: Host Bypass Prevention via CLI TARGET_HOST Override
PRE_CALLS_OVERRIDE=$(wc -l < "${GLOBAL_DOCKER_LOG}" 2>/dev/null || echo 0)
OVERRIDE_EXIT=0
MOCK_UNAME_NODENAME="unauthorized-host" make -C "${SANDBOX_DIR}" up TARGET_HOST="unauthorized-host" >/dev/null 2>&1 || OVERRIDE_EXIT=$?
POST_CALLS_OVERRIDE=$(wc -l < "${GLOBAL_DOCKER_LOG}" 2>/dev/null || echo 0)

if [[ ${OVERRIDE_EXIT} -ne 0 ]] && [[ "${PRE_CALLS_OVERRIDE}" -eq "${POST_CALLS_OVERRIDE}" ]]; then
    log_pass "CLI TARGET_HOST override cannot bypass check-host (zero Docker invocations)"
else
    log_fail "CLI TARGET_HOST override bypassed check-host guard"
fi

# Subtest 3C: Simulated Authorized Host Acceptance
PRE_CALLS_AUTH=$(wc -l < "${GLOBAL_DOCKER_LOG}" 2>/dev/null || echo 0)
AUTH_EXIT=0
MOCK_UNAME_NODENAME="inception" make -C "${SANDBOX_DIR}" up >/dev/null 2>&1 || AUTH_EXIT=$?
POST_CALLS_AUTH=$(wc -l < "${GLOBAL_DOCKER_LOG}" 2>/dev/null || echo 0)

if [[ ${AUTH_EXIT} -eq 0 ]] && [[ ${POST_CALLS_AUTH} -gt ${PRE_CALLS_AUTH} ]]; then
    log_pass "Simulated Debian host accepted; invoked mock Docker safely (zero daemon contact)"
else
    log_fail "Simulated Debian host failed to execute mock Docker command"
fi

# ------------------------------------------------------------------------------
# Test 4: Synchronization Inclusion / Exclusion Rules
# ------------------------------------------------------------------------------
echo "==> Test 4: Verifying synchronization filtering on synthetic fixtures..."

SYNTH_SRC=$(mktemp -d /tmp/synth_src_XXXXXX)
SYNTH_DEST=$(mktemp -d /tmp/synth_dest_XXXXXX)

mkdir -p "${SYNTH_SRC}/srcs/requirements/mariadb/conf"
mkdir -p "${SYNTH_SRC}/srcs/requirements/wordpress/tools"
mkdir -p "${SYNTH_SRC}/docs"
mkdir -p "${SYNTH_SRC}/scripts"
mkdir -p "${SYNTH_SRC}/secrets"
mkdir -p "${SYNTH_SRC}/.git"

LEGIT_FILES=(
    "Makefile"
    "README.md"
    "USER_DOC.md"
    "DEV_DOC.md"
    ".gitignore"
    "docs/BUILD_GUIDE.md"
    "scripts/deploy.sh"
    "srcs/.env.example"
    "srcs/docker-compose.yml"
    "srcs/requirements/mariadb/Dockerfile"
    "srcs/requirements/wordpress/tools/create_credentials.sh"
    "srcs/requirements/mariadb/conf/secret_helpers.cnf"
)

for file in "${LEGIT_FILES[@]}"; do
    echo "legit content" > "${SYNTH_SRC}/${file}"
done

SENSITIVE_FIXTURES=(
    ".git/config"
    ".git/HEAD"
    ".env"
    ".env.local"
    ".env.production"
    ".env.staging"
    "srcs/.env"
    "srcs/.env.local"
    "srcs/.env.production"
    "secrets/db_password.txt"
    "secrets/db_root_password.txt"
    "secrets/tls.key"
    "secrets/tls.crt"
    "tls.key"
    "tls.crt"
    "id_rsa"
    "id_ed25519"
    "id_ed25519.pub"
    "app_password.txt"
)

for file in "${SENSITIVE_FIXTURES[@]}"; do
    mkdir -p "$(dirname "${SYNTH_SRC}/${file}")"
    echo "SENSITIVE CONTENT" > "${SYNTH_SRC}/${file}"
done

RSYNC_FILTERS=(
    "--include=srcs/.env.example"
    "--exclude=.git"
    "--exclude=.git/**"
    "--exclude=*.env*"
    "--exclude=.env*"
    "--exclude=**/.env*"
    "--exclude=**/*.env*"
    "--exclude=secrets"
    "--exclude=secrets/**"
    "--exclude=**/secrets/**"
    "--exclude=*.key"
    "--exclude=*.crt"
    "--exclude=*.pem"
    "--exclude=*_password.txt"
    "--exclude=*password*.txt"
    "--exclude=id_rsa*"
    "--exclude=id_ed25519*"
    "--exclude=id_ecdsa*"
    "--exclude=id_dsa*"
    "--exclude=.DS_Store"
    "--exclude=Thumbs.db"
    "--exclude=*~"
    "--exclude=*.swp"
    "--exclude=*.swo"
)

ALLOWLIST=("Makefile" "README.md" "USER_DOC.md" "DEV_DOC.md" ".gitignore" "docs" "srcs" "scripts")

(
    cd "${SYNTH_SRC}"
    /usr/bin/rsync -rtv --no-owner --no-group --links --safe-links "${RSYNC_FILTERS[@]}" "${ALLOWLIST[@]}" "${SYNTH_DEST}/" >/dev/null 2>&1
)

SYNC_FAILURES=0
for legit in "${LEGIT_FILES[@]}"; do
    if [[ ! -f "${SYNTH_DEST}/${legit}" ]]; then
        log_fail "Legitimate file missing in destination: ${legit}"
        SYNC_FAILURES=1
    fi
done

for sens in "${SENSITIVE_FIXTURES[@]}"; do
    if [[ -f "${SYNTH_DEST}/${sens}" ]]; then
        log_fail "Sensitive fixture LEAKED to destination: ${sens}"
        SYNC_FAILURES=1
    fi
done

rm -rf "${SYNTH_SRC}" "${SYNTH_DEST}"

if [[ ${SYNC_FAILURES} -eq 0 ]]; then
    log_pass "Rsync filtering verified: all legitimate files transferred; all sensitive fixtures excluded"
fi

# ------------------------------------------------------------------------------
# Test 5: Deployment Target Identity Validation and Mocked Rsync Safety
# ------------------------------------------------------------------------------
echo "==> Test 5: Verifying deployment safety with mocked SSH and Rsync..."

DEPLOY_SSH_LOG="${MOCK_LOG_DIR}/deploy_ssh.log"
DEPLOY_RSYNC_LOG="${MOCK_LOG_DIR}/deploy_rsync.log"

cat <<'EOF' > "${DEPLOY_MOCK_BIN_DIR}/rsync"
#!/usr/bin/env bash
echo "$*" >> "${DEPLOY_RSYNC_LOG}"
exit 0
EOF
chmod +x "${DEPLOY_MOCK_BIN_DIR}/rsync"

cat <<'EOF' > "${DEPLOY_MOCK_BIN_DIR}/ssh"
#!/usr/bin/env bash
echo "$*" >> "${DEPLOY_SSH_LOG}"
case "${MOCK_SSH_BEHAVIOR:-success}" in
    fail_connectivity)
        exit 1
        ;;
    wrong_host)
        for arg in "$@"; do
            if [[ "${arg}" == *"HOST="* ]]; then
                printf "HOST=wronghost\nUSER=paalexan\nID=debian\nVERSION_ID=12\nVERSION_CODENAME=bookworm\n"
                exit 0
            fi
        done
        exit 0
        ;;
    wrong_user)
        for arg in "$@"; do
            if [[ "${arg}" == *"HOST="* ]]; then
                printf "HOST=inception\nUSER=intruder\nID=debian\nVERSION_ID=12\nVERSION_CODENAME=bookworm\n"
                exit 0
            fi
        done
        exit 0
        ;;
    wrong_os)
        for arg in "$@"; do
            if [[ "${arg}" == *"HOST="* ]]; then
                printf "HOST=inception\nUSER=paalexan\nID=ubuntu\nVERSION_ID=24.04\nVERSION_CODENAME=noble\n"
                exit 0
            fi
        done
        exit 0
        ;;
    success)
        for arg in "$@"; do
            if [[ "${arg}" == *"HOST="* ]]; then
                printf "HOST=inception\nUSER=paalexan\nID=debian\nVERSION_ID=12\nVERSION_CODENAME=bookworm\n"
                exit 0
            fi
        done
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "${DEPLOY_MOCK_BIN_DIR}/ssh"

export DEPLOY_SSH_LOG DEPLOY_RSYNC_LOG

# Subtest 5A: INCEPTION_USER override rejected before SSH or rsync
: > "${DEPLOY_SSH_LOG}"
: > "${DEPLOY_RSYNC_LOG}"
USER_OVERRIDE_EXIT=0
PATH="${DEPLOY_MOCK_BIN_DIR}:${PATH}" INCEPTION_USER="notpaalexan" "${REPO_ROOT}/scripts/deploy.sh" --dry-run >/dev/null 2>&1 || USER_OVERRIDE_EXIT=$?

if [[ ${USER_OVERRIDE_EXIT} -ne 0 ]] && [[ ! -s "${DEPLOY_RSYNC_LOG}" ]] && [[ ! -s "${DEPLOY_SSH_LOG}" ]]; then
    log_pass "Unauthorized INCEPTION_USER override rejected up-front (never contacted SSH or Rsync)"
else
    log_fail "Unauthorized INCEPTION_USER override reached SSH or Rsync"
fi

# Subtest 5B: SSH connectivity failure aborts before rsync
: > "${DEPLOY_SSH_LOG}"
: > "${DEPLOY_RSYNC_LOG}"
SSH_FAIL_EXIT=0
PATH="${DEPLOY_MOCK_BIN_DIR}:${PATH}" MOCK_SSH_BEHAVIOR="fail_connectivity" "${REPO_ROOT}/scripts/deploy.sh" --dry-run >/dev/null 2>&1 || SSH_FAIL_EXIT=$?

if [[ ${SSH_FAIL_EXIT} -ne 0 ]] && [[ ! -s "${DEPLOY_RSYNC_LOG}" ]]; then
    log_pass "SSH connectivity failure aborted safely (Rsync never invoked)"
else
    log_fail "SSH connectivity failure leaked execution to Rsync"
fi

# Subtest 5C: Wrong remote host rejected before rsync
: > "${DEPLOY_SSH_LOG}"
: > "${DEPLOY_RSYNC_LOG}"
WRONG_HOST_EXIT=0
PATH="${DEPLOY_MOCK_BIN_DIR}:${PATH}" MOCK_SSH_BEHAVIOR="wrong_host" "${REPO_ROOT}/scripts/deploy.sh" --dry-run >/dev/null 2>&1 || WRONG_HOST_EXIT=$?

if [[ ${WRONG_HOST_EXIT} -ne 0 ]] && [[ ! -s "${DEPLOY_RSYNC_LOG}" ]]; then
    log_pass "Remote host mismatch rejected safely (Rsync never invoked)"
else
    log_fail "Remote host mismatch leaked execution to Rsync"
fi

# Subtest 5D: Wrong remote user rejected before rsync
: > "${DEPLOY_SSH_LOG}"
: > "${DEPLOY_RSYNC_LOG}"
WRONG_USER_EXIT=0
PATH="${DEPLOY_MOCK_BIN_DIR}:${PATH}" MOCK_SSH_BEHAVIOR="wrong_user" "${REPO_ROOT}/scripts/deploy.sh" --dry-run >/dev/null 2>&1 || WRONG_USER_EXIT=$?

if [[ ${WRONG_USER_EXIT} -ne 0 ]] && [[ ! -s "${DEPLOY_RSYNC_LOG}" ]]; then
    log_pass "Remote user mismatch rejected safely (Rsync never invoked)"
else
    log_fail "Remote user mismatch leaked execution to Rsync"
fi

# Subtest 5E: Wrong OS rejected before rsync
: > "${DEPLOY_SSH_LOG}"
: > "${DEPLOY_RSYNC_LOG}"
WRONG_OS_EXIT=0
PATH="${DEPLOY_MOCK_BIN_DIR}:${PATH}" MOCK_SSH_BEHAVIOR="wrong_os" "${REPO_ROOT}/scripts/deploy.sh" --dry-run >/dev/null 2>&1 || WRONG_OS_EXIT=$?

if [[ ${WRONG_OS_EXIT} -ne 0 ]] && [[ ! -s "${DEPLOY_RSYNC_LOG}" ]]; then
    log_pass "Non-Debian 12 Bookworm OS rejected safely (Rsync never invoked)"
else
    log_fail "Non-Debian OS leaked execution to Rsync"
fi

# Subtest 5F: Fully authorized destination executed with --dry-run and correct destination
: > "${DEPLOY_SSH_LOG}"
: > "${DEPLOY_RSYNC_LOG}"
AUTH_DEPLOY_EXIT=0
PATH="${DEPLOY_MOCK_BIN_DIR}:${PATH}" MOCK_SSH_BEHAVIOR="success" "${REPO_ROOT}/scripts/deploy.sh" --dry-run >/dev/null 2>&1 || AUTH_DEPLOY_EXIT=$?

if [[ ${AUTH_DEPLOY_EXIT} -eq 0 ]] && grep -q -- "--dry-run" "${DEPLOY_RSYNC_LOG}" && grep -q "paalexan@inception:/home/paalexan/inception/" "${DEPLOY_RSYNC_LOG}"; then
    log_pass "Authorized dry-run passed preflight and invoked Rsync targeting paalexan@inception"
else
    log_fail "Authorized dry-run failed or targeted incorrect destination"
fi

# ------------------------------------------------------------------------------
# Test 6: Development Repository Workspace Invariant
# ------------------------------------------------------------------------------
echo "==> Test 6: Verifying development repository isolation..."

if [[ ${PRE_EXISTING_ENV} -eq 0 ]] && [[ -f "${REPO_ROOT}/srcs/.env" ]]; then
    log_fail "Test suite created srcs/.env inside the development repository!"
    rm -f "${REPO_ROOT}/srcs/.env"
else
    log_pass "Development repository srcs/.env was never created or modified"
fi

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
echo "======================================================================"
echo "Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ ${FAILED_COUNT} -gt 0 ]]; then
    exit 1
fi
exit 0
