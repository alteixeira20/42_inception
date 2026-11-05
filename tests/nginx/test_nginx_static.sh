#!/usr/bin/env bash
# ==============================================================================
# Inception NGINX Static Invariant & Configuration Test Suite
#
# Validates NGINX Dockerfile, configurations, entrypoint logic, and security rules
# without requiring Docker daemon contact or elevated privileges.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
NGINX_DIR="${REPO_ROOT}/srcs/requirements/nginx"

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
echo "Inception NGINX Static Invariant & Security Test Suite"
echo "======================================================================"

# ------------------------------------------------------------------------------
# 1. File Structure and Encoding Invariants
# ------------------------------------------------------------------------------
echo "==> Section 1: Verifying file structure and character encoding..."

REQUIRED_FILES=(
    "${NGINX_DIR}/Dockerfile"
    "${NGINX_DIR}/.dockerignore"
    "${NGINX_DIR}/conf/nginx.conf"
    "${NGINX_DIR}/conf/default.conf"
    "${NGINX_DIR}/conf/50x.html"
    "${NGINX_DIR}/tools/entrypoint.sh"
)

ALL_FILES_EXIST=1
for file in "${REQUIRED_FILES[@]}"; do
    if [[ ! -f "$file" ]]; then
        log_fail "Missing required file: ${file}"
        ALL_FILES_EXIST=0
    fi
done

if [[ "$ALL_FILES_EXIST" -eq 1 ]]; then
    log_pass "All required NGINX service files exist."
fi

# Check for absence of forbidden em dash characters using locale-independent UTF-8 byte scanning
SCAN_OUTPUT=$(python3 -c '
import os, sys
em_dash_byte = b"\xe2\x80\x94"
found = []
for root_dir in sys.argv[1:]:
    for root, _, files in os.walk(root_dir):
        for fname in files:
            fpath = os.path.join(root, fname)
            with open(fpath, "rb") as f:
                if em_dash_byte in f.read():
                    found.append(fpath)
if found:
    for p in found:
        print(f"Forbidden em dash byte found in {p}", file=sys.stderr)
    sys.exit(len(found))
sys.exit(0)
' "${NGINX_DIR}" "${SCRIPT_DIR}" 2>&1 || true)

if [[ -z "${SCAN_OUTPUT}" ]]; then
    log_pass "Strict encoding verified: Zero em dash characters in NGINX files."
else
    log_fail "Found forbidden em dash byte(s): ${SCAN_OUTPUT}"
fi

# Regression test: verify scanner distinguishes literal backslash-u sequence from actual Unicode em dash
REG_TMP=$(mktemp -d /tmp/inception_encoding_reg_XXXXXX)
printf '%s' '\u2014' > "${REG_TMP}/literal_sequence.txt"
printf '\xe2\x80\x94' > "${REG_TMP}/actual_em_dash.txt"

# 1. Scanner must NOT flag literal backslash-u sequence
if python3 -c '
import sys
em_dash_byte = b"\xe2\x80\x94"
with open(sys.argv[1], "rb") as f:
    if em_dash_byte in f.read():
        sys.exit(1)
sys.exit(0)
' "${REG_TMP}/literal_sequence.txt"; then
    log_pass "Encoding regression verified: Literal backslash-u sequence correctly ignored."
else
    log_fail "Encoding regression failure: Literal backslash-u sequence falsely flagged as em dash."
fi

# 2. Scanner MUST flag actual UTF-8 em dash byte sequence
if python3 -c '
import sys
em_dash_byte = b"\xe2\x80\x94"
with open(sys.argv[1], "rb") as f:
    if em_dash_byte in f.read():
        sys.exit(0)
sys.exit(1)
' "${REG_TMP}/actual_em_dash.txt"; then
    log_pass "Encoding regression verified: Actual UTF-8 em dash character reliably detected."
else
    log_fail "Encoding regression failure: Actual UTF-8 em dash byte was not detected."
fi
rm -rf "${REG_TMP}"

# ------------------------------------------------------------------------------
# 2. Dockerfile Contract & Invariants
# ------------------------------------------------------------------------------
echo "==> Section 2: Verifying Dockerfile architecture and compliance..."

DOCKERFILE="${NGINX_DIR}/Dockerfile"

# Base image check: debian:bookworm-slim
if grep -qE '^FROM[[:space:]]+debian:bookworm-slim' "${DOCKERFILE}"; then
    log_pass "Base image verified: debian:bookworm-slim (custom image, no prebuilt application image)."
else
    log_fail "Dockerfile does not use 'debian:bookworm-slim' base image."
fi

# Package installation check
if grep -q "apt-get install" "${DOCKERFILE}" && grep -q "nginx" "${DOCKERFILE}"; then
    log_pass "Package installation verified: NGINX installed from Debian repository."
else
    log_fail "Dockerfile does not install NGINX via apt-get."
fi

# APT cache cleanup
if grep -q "rm -rf /var/lib/apt/lists" "${DOCKERFILE}"; then
    log_pass "Cache minimization verified: apt lists cleared."
else
    log_fail "Dockerfile does not clean /var/lib/apt/lists."
fi

# Default site removal
if grep -q "sites-enabled" "${DOCKERFILE}"; then
    log_pass "Default cleanup verified: Default sites-enabled removed."
else
    log_fail "Dockerfile does not remove default Debian sites-enabled."
fi

# Port exposure check: EXPOSE 443 only; never 80
if grep -qE '^EXPOSE[[:space:]]+443' "${DOCKERFILE}"; then
    log_pass "Exposed port verified: Port 443 exposed for HTTPS."
else
    log_fail "Dockerfile does not expose port 443."
fi

if grep -qE '^EXPOSE[[:space:]]+.*[[:space:]]80([[:space:]]|$)' "${DOCKERFILE}" || grep -qE '^EXPOSE[[:space:]]+80([[:space:]]|$)' "${DOCKERFILE}"; then
    log_fail "Dockerfile must not expose HTTP port 80."
else
    log_pass "Port isolation verified: HTTP port 80 is strictly absent from EXPOSE."
fi

# Foreground execution check
if grep -q 'CMD \["nginx", "-g", "daemon off;"\]' "${DOCKERFILE}"; then
    log_pass "Process model verified: CMD executes 'nginx -g \"daemon off;\"' in foreground."
else
    log_fail "Dockerfile CMD does not run 'nginx -g \"daemon off;\"'."
fi

# Absence of artificial loops
if grep -qE '(tail -f|sleep infinity|while true)' "${DOCKERFILE}"; then
    log_fail "Disallowed artificial loop found in Dockerfile."
else
    log_pass "Process integrity verified: No artificial keep-alive loops in Dockerfile."
fi

# ------------------------------------------------------------------------------
# 3. Static & Semantic Configuration Validation
# ------------------------------------------------------------------------------
echo "==> Section 3: Verifying NGINX configuration syntax and directives..."

if python3 "${SCRIPT_DIR}/verify_nginx_config.py"; then
    log_pass "Configuration parser verified all directives, TLS policies, and security rules."
else
    log_fail "verify_nginx_config.py reported configuration failures."
fi

# ------------------------------------------------------------------------------
# 4. Entrypoint Validation & Secret Invariants
# ------------------------------------------------------------------------------
echo "==> Section 4: Testing entrypoint script error handling and lifecycle..."

ENTRYPOINT="${NGINX_DIR}/tools/entrypoint.sh"

if [[ -x "${ENTRYPOINT}" ]]; then
    log_pass "Entrypoint script is executable."
else
    log_fail "Entrypoint script is not marked executable."
fi

# Test missing certificate behavior
TEST_TMP=$(mktemp -d /tmp/inception_nginx_static_XXXXXX)
trap 'rm -rf "${TEST_TMP}"' EXIT

CERT_MISSING_OUTPUT=$(TLS_CERT_FILE="${TEST_TMP}/nonexistent_cert" \
                     TLS_KEY_FILE="${TEST_TMP}/nonexistent_key" \
                     bash "${ENTRYPOINT}" 2>&1 || true)
if echo "${CERT_MISSING_OUTPUT}" | grep -q "FATAL: TLS certificate not found"; then
    log_pass "Missing certificate guard verified: Entrypoint aborts with clear error."
else
    log_fail "Entrypoint did not properly abort when certificate was missing."
fi

# Create empty certificate file and test empty certificate behavior
touch "${TEST_TMP}/empty_cert"
CERT_EMPTY_OUTPUT=$(TLS_CERT_FILE="${TEST_TMP}/empty_cert" \
                    TLS_KEY_FILE="${TEST_TMP}/nonexistent_key" \
                    bash "${ENTRYPOINT}" 2>&1 || true)
if echo "${CERT_EMPTY_OUTPUT}" | grep -q "FATAL: TLS certificate file at .* is empty"; then
    log_pass "Empty certificate guard verified: Entrypoint aborts on empty certificate."
else
    log_fail "Entrypoint did not properly abort when certificate was empty."
fi

# Create dummy cert but missing key
echo "DUMMY_CERT_DATA" > "${TEST_TMP}/dummy_cert"
KEY_MISSING_OUTPUT=$(TLS_CERT_FILE="${TEST_TMP}/dummy_cert" \
                    TLS_KEY_FILE="${TEST_TMP}/nonexistent_key" \
                    bash "${ENTRYPOINT}" 2>&1 || true)
if echo "${KEY_MISSING_OUTPUT}" | grep -q "FATAL: TLS private key not found"; then
    log_pass "Missing key guard verified: Entrypoint aborts when private key is missing."
else
    log_fail "Entrypoint did not properly abort when private key was missing."
fi

# Test empty private key behavior
touch "${TEST_TMP}/empty_key"
KEY_EMPTY_OUTPUT=$(TLS_CERT_FILE="${TEST_TMP}/dummy_cert" \
                   TLS_KEY_FILE="${TEST_TMP}/empty_key" \
                   bash "${ENTRYPOINT}" 2>&1 || true)
if echo "${KEY_EMPTY_OUTPUT}" | grep -q "FATAL: TLS private key file at .* is empty"; then
    log_pass "Empty private key guard verified: Entrypoint aborts on empty key."
else
    log_fail "Entrypoint did not properly abort when key was empty."
fi

# Test invalid certificate format with openssl
echo "NOT_A_VALID_X509_CERT" > "${TEST_TMP}/corrupt_cert"
echo "NOT_A_VALID_PKEY" > "${TEST_TMP}/corrupt_key"
CORRUPT_CERT_OUTPUT=$(TLS_CERT_FILE="${TEST_TMP}/corrupt_cert" \
                      TLS_KEY_FILE="${TEST_TMP}/corrupt_key" \
                      bash "${ENTRYPOINT}" 2>&1 || true)
if echo "${CORRUPT_CERT_OUTPUT}" | grep -q "FATAL: File at .* is not a valid X.509 certificate"; then
    log_pass "Invalid certificate format guard verified: OpenSSL validation rejects corrupt certificate."
else
    log_fail "Entrypoint did not reject corrupt certificate format."
fi

# Test invalid private key format with valid self-signed cert fixture
if command -v openssl >/dev/null 2>&1; then
    openssl req -x509 -newkey rsa:2048 -nodes \
        -keyout "${TEST_TMP}/valid_key.pem" \
        -out "${TEST_TMP}/valid_cert.pem" \
        -days 1 -subj "/CN=test" 2>/dev/null || true
    if [[ -f "${TEST_TMP}/valid_cert.pem" ]]; then
        CORRUPT_KEY_OUTPUT=$(TLS_CERT_FILE="${TEST_TMP}/valid_cert.pem" \
                             TLS_KEY_FILE="${TEST_TMP}/corrupt_key" \
                             bash "${ENTRYPOINT}" 2>&1 || true)
        if echo "${CORRUPT_KEY_OUTPUT}" | grep -q "FATAL: File at .* is not a valid private key"; then
            log_pass "Invalid private key format guard verified: OpenSSL validation rejects corrupt key."
        else
            log_fail "Entrypoint did not reject corrupt private key format."
        fi
    fi
fi

# Test negative entrypoint behavior: valid certificate with mismatched private key
# Configure offline mock NGINX binary to simulate NGINX configuration syntax verification
MOCK_BIN_DIR="${TEST_TMP}/bin"
mkdir -p "${MOCK_BIN_DIR}"
cat <<'EOF' > "${MOCK_BIN_DIR}/nginx"
#!/usr/bin/env bash
if [[ "$*" == *"-t"* ]]; then
    CERT="${TLS_CERT_FILE:-/run/secrets/tls_cert}"
    KEY="${TLS_KEY_FILE:-/run/secrets/tls_key}"
    if [[ -f "$CERT" && -f "$KEY" ]]; then
        CERT_PUB=$(openssl x509 -in "$CERT" -pubkey -noout 2>/dev/null || true)
        KEY_PUB=$(openssl pkey -in "$KEY" -pubout 2>/dev/null || true)
        if [[ -n "$CERT_PUB" && -n "$KEY_PUB" && "$CERT_PUB" != "$KEY_PUB" ]]; then
            echo "nginx: [emerg] SSL_CTX_use_PrivateKey_file() failed (SSL: error:0B080074:x509 certificate routines:X509_check_private_key:key values mismatch)" >&2
            echo "nginx: configuration file /etc/nginx/nginx.conf test failed" >&2
            exit 1
        fi
    fi
    echo "nginx: the configuration file /etc/nginx/nginx.conf syntax is ok"
    echo "nginx: configuration file /etc/nginx/nginx.conf test is successful"
    exit 0
fi
exec "$@"
EOF
chmod +x "${MOCK_BIN_DIR}/nginx"

if command -v openssl >/dev/null 2>&1; then
    openssl req -x509 -newkey rsa:2048 -nodes \
        -keyout "${TEST_TMP}/key_a.pem" \
        -out "${TEST_TMP}/cert_a.pem" \
        -days 1 -subj "/CN=domainA" 2>/dev/null || true

    openssl req -x509 -newkey rsa:2048 -nodes \
        -keyout "${TEST_TMP}/key_b.pem" \
        -out "${TEST_TMP}/cert_b.pem" \
        -days 1 -subj "/CN=domainB" 2>/dev/null || true

    if [[ -f "${TEST_TMP}/cert_a.pem" && -f "${TEST_TMP}/key_b.pem" ]]; then
        MISMATCH_OUTPUT=$(PATH="${MOCK_BIN_DIR}:${PATH}" \
                          TLS_CERT_FILE="${TEST_TMP}/cert_a.pem" \
                          TLS_KEY_FILE="${TEST_TMP}/key_b.pem" \
                          bash "${ENTRYPOINT}" true 2>&1 || true)
        if echo "${MISMATCH_OUTPUT}" | grep -q "FATAL: NGINX configuration syntax check failed" && \
           echo "${MISMATCH_OUTPUT}" | grep -q "key values mismatch"; then
            log_pass "Mismatched key pair guard verified: NGINX configuration validation rejects mismatched pair."
        else
            log_fail "Entrypoint did not reject mismatched certificate and private key."
        fi

        MATCH_OUTPUT=$(PATH="${MOCK_BIN_DIR}:${PATH}" \
                       TLS_CERT_FILE="${TEST_TMP}/cert_a.pem" \
                       TLS_KEY_FILE="${TEST_TMP}/key_a.pem" \
                       bash "${ENTRYPOINT}" true 2>&1 || true)
        if echo "${MATCH_OUTPUT}" | grep -q "Configuration syntax validated successfully"; then
            log_pass "Matching key pair verified: NGINX configuration validation succeeds on matching pair."
        else
            log_fail "Entrypoint rejected a valid matching certificate and private key."
        fi
    fi
fi

# Check foreground handover in entrypoint
if grep -q 'exec "\$@"' "${ENTRYPOINT}"; then
    log_pass "Signal propagation verified: Entrypoint uses 'exec \"\$@\"' for foreground handover."
else
    log_fail "Entrypoint does not use 'exec \"\$@\"' for process handover."
fi

# ------------------------------------------------------------------------------
# 5. Security Invariants and Repository Hygiene
# ------------------------------------------------------------------------------
echo "==> Section 5: Verifying secret isolation and repository hygiene..."

# Ensure no private key headers or certificates exist in the service tree
LEAKED_KEYS=$(grep -rnE 'BEGIN (RSA |EC )?PRIVATE KEY' "${NGINX_DIR}" 2>/dev/null || true)
if [[ -z "${LEAKED_KEYS}" ]]; then
    log_pass "Credential hygiene verified: No private keys embedded in NGINX service directory."
else
    log_fail "Embedded private key found in NGINX service files: ${LEAKED_KEYS}"
fi

# Verify .dockerignore filters
DOCKERIGNORE="${NGINX_DIR}/.dockerignore"
for pattern in "\*.key" "\*.crt" "\*.pem" "\*.env"; do
    if grep -q "${pattern}" "${DOCKERIGNORE}"; then
        log_pass "Dockerignore rule verified: ${pattern} excluded from image build context."
    else
        log_fail "Missing ${pattern} in .dockerignore."
    fi
done

# ------------------------------------------------------------------------------
# Results Summary
# ------------------------------------------------------------------------------
echo "======================================================================"
echo "Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ "${FAILED_COUNT}" -gt 0 ]]; then
    exit 1
fi
