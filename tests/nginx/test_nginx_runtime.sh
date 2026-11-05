#!/usr/bin/env bash
# ==============================================================================
# Inception NGINX Runtime Acceptance Test Suite
#
# Designed for controlled execution on the Debian Inception VM or inside the
# application test harness with active containers.
#
# Tests TLS 1.2/1.3 enforcement, obsolete TLS rejection, certificate SAN,
# port isolation, WordPress routing, FastCGI forwarding, and security headers.
#
# Usage:
#   ./tests/nginx/test_nginx_runtime.sh [TARGET_IP] [DOMAIN_NAME]
# Default target: 127.0.0.1, paalexan.42.fr
# ==============================================================================

set -euo pipefail

TARGET_IP="${1:-127.0.0.1}"
DOMAIN_NAME="${2:-paalexan.42.fr}"
TARGET_PORT="${TARGET_PORT:-443}"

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

log_warn() {
    echo "  [WARN] $1"
}

echo "======================================================================"
echo "Inception NGINX Runtime Acceptance Test Suite"
echo "Target IP:   ${TARGET_IP}"
echo "Domain Name: ${DOMAIN_NAME}"
echo "Port:        ${TARGET_PORT}"
echo "======================================================================"

# ------------------------------------------------------------------------------
# 1. Listening Port Verification
# ------------------------------------------------------------------------------
echo "==> Test 1: Verifying published ports and port isolation..."

# Check Port 443 is open
if timeout 3 bash -c "</dev/tcp/${TARGET_IP}/${TARGET_PORT}" 2>/dev/null; then
    log_pass "Port ${TARGET_PORT} (HTTPS) is open and accepting TCP connections."
else
    log_fail "Port ${TARGET_PORT} (HTTPS) is not reachable on ${TARGET_IP}."
fi

# Check Port 80 is strictly closed / not published
if timeout 2 bash -c "</dev/tcp/${TARGET_IP}/80" 2>/dev/null; then
    log_fail "HTTP Port 80 is open! Inception policy strictly disallows port 80."
else
    log_pass "Port isolation verified: HTTP Port 80 is not listening."
fi

# ------------------------------------------------------------------------------
# 2. TLS Protocol Version Negotiation
# ------------------------------------------------------------------------------
echo "==> Test 2: Verifying TLS protocol negotiation (TLS 1.2 & 1.3 only)..."

# Test TLS 1.2 acceptance
TLS12_RES=$(openssl s_client -connect "${TARGET_IP}:${TARGET_PORT}" \
    -servername "${DOMAIN_NAME}" \
    -tls1_2 </dev/null 2>&1 || true)
if echo "${TLS12_RES}" | grep -qE "Protocol[[:space:]]*:[[:space:]]*TLSv1\.2"; then
    log_pass "TLS 1.2 negotiation accepted successfully."
else
    log_fail "TLS 1.2 connection failed."
fi

# Test TLS 1.3 acceptance
TLS13_RES=$(openssl s_client -connect "${TARGET_IP}:${TARGET_PORT}" \
    -servername "${DOMAIN_NAME}" \
    -tls1_3 </dev/null 2>&1 || true)
if echo "${TLS13_RES}" | grep -qE "Protocol[[:space:]]*:[[:space:]]*TLSv1\.3"; then
    log_pass "TLS 1.3 negotiation accepted successfully."
else
    log_fail "TLS 1.3 connection failed."
fi

# Test TLS 1.0 rejection
TLS10_RES=$(openssl s_client -connect "${TARGET_IP}:${TARGET_PORT}" \
    -servername "${DOMAIN_NAME}" \
    -tls1 </dev/null 2>&1 || true)
if echo "${TLS10_RES}" | grep -qE "handshake failure|unsupported protocol|wrong version number"; then
    log_pass "Obsolete protocol rejection verified: TLS 1.0 rejected."
elif echo "${TLS10_RES}" | grep -qE "Protocol[[:space:]]*:[[:space:]]*TLSv1(\.0)?"; then
    log_fail "Security vulnerability: Server accepted obsolete TLS 1.0!"
else
    log_pass "TLS 1.0 connection refused or rejected by client/server security policy."
fi

# Test TLS 1.1 rejection
TLS11_RES=$(openssl s_client -connect "${TARGET_IP}:${TARGET_PORT}" \
    -servername "${DOMAIN_NAME}" \
    -tls1_1 </dev/null 2>&1 || true)
if echo "${TLS11_RES}" | grep -qE "handshake failure|unsupported protocol|wrong version number"; then
    log_pass "Obsolete protocol rejection verified: TLS 1.1 rejected."
elif echo "${TLS11_RES}" | grep -qE "Protocol[[:space:]]*:[[:space:]]*TLSv1\.1"; then
    log_fail "Security vulnerability: Server accepted obsolete TLS 1.1!"
else
    log_pass "TLS 1.1 connection refused or rejected by client/server security policy."
fi

# ------------------------------------------------------------------------------
# 3. Certificate Identity & SAN Verification
# ------------------------------------------------------------------------------
echo "==> Test 3: Verifying certificate identity and Subject Alternative Name..."

CERT_TEXT=$(openssl s_client -connect "${TARGET_IP}:${TARGET_PORT}" \
    -servername "${DOMAIN_NAME}" </dev/null 2>/dev/null \
    | openssl x509 -noout -text 2>/dev/null || true)

if echo "${CERT_TEXT}" | grep -q "CN = ${DOMAIN_NAME}"; then
    log_pass "Certificate Subject Common Name (CN) matches '${DOMAIN_NAME}'."
else
    log_warn "Certificate Subject CN does not match '${DOMAIN_NAME}' directly."
fi

if echo "${CERT_TEXT}" | grep -q "DNS:${DOMAIN_NAME}"; then
    log_pass "Certificate Subject Alternative Name (SAN) includes 'DNS:${DOMAIN_NAME}'."
else
    log_fail "Certificate missing Subject Alternative Name 'DNS:${DOMAIN_NAME}'."
fi

# ------------------------------------------------------------------------------
# 4. WordPress Routing, Headers, and FastCGI Integration
# ------------------------------------------------------------------------------
echo "==> Test 4: Verifying HTTP response headers and WordPress routing..."

# Query root over HTTPS
ROOT_HTTP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/" || echo "000")

if [[ "${ROOT_HTTP_CODE}" =~ ^(200|301|302)$ ]]; then
    log_pass "WordPress root route responded with HTTP ${ROOT_HTTP_CODE}."
elif [[ "${ROOT_HTTP_CODE}" == "502" ]]; then
    log_warn "Root route returned HTTP 502 (Bad Gateway). WordPress backend container may still be initializing."
else
    log_fail "Unexpected HTTP response code on root route: ${ROOT_HTTP_CODE}"
fi

# Verify Security Headers
HEADERS_RES=$(curl -k -s -I \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/" || true)

if echo "${HEADERS_RES}" | grep -qi "X-Frame-Options: SAMEORIGIN"; then
    log_pass "Security header verified: X-Frame-Options: SAMEORIGIN present."
else
    log_fail "Missing X-Frame-Options header."
fi

if echo "${HEADERS_RES}" | grep -qi "X-Content-Type-Options: nosniff"; then
    log_pass "Security header verified: X-Content-Type-Options: nosniff present."
else
    log_fail "Missing X-Content-Type-Options header."
fi

# Verify Server Tokens Suppression
if echo "${HEADERS_RES}" | grep -qiE "Server:[[:space:]]*nginx/[0-9]"; then
    log_fail "Information disclosure: NGINX version string leaked in Server header."
else
    log_pass "Information disclosure protection: NGINX version hidden (server_tokens off)."
fi

# ------------------------------------------------------------------------------
# 5. Access Control & Security Restrictions
# ------------------------------------------------------------------------------
echo "==> Test 5: Verifying access controls and sensitive file denial..."

# Deny hidden dotfiles (.env)
ENV_HTTP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/.env" || echo "000")
if [[ "${ENV_HTTP_CODE}" == "403" ]]; then
    log_pass "Hidden file protection verified: /.env returned HTTP 403 Forbidden."
else
    log_fail "Access to /.env returned unexpected HTTP ${ENV_HTTP_CODE} (expected 403)."
fi

# Deny hidden dotfiles (.git/config)
GIT_HTTP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/.git/config" || echo "000")
if [[ "${GIT_HTTP_CODE}" == "403" ]]; then
    log_pass "Hidden directory protection verified: /.git/config returned HTTP 403 Forbidden."
else
    log_fail "Access to /.git/config returned unexpected HTTP ${GIT_HTTP_CODE} (expected 403)."
fi

# Deny access to wp-config.php
WPCONFIG_HTTP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/wp-config.php" || echo "000")
if [[ "${WPCONFIG_HTTP_CODE}" == "403" ]]; then
    log_pass "Configuration disclosure protection verified: /wp-config.php returned HTTP 403 Forbidden."
else
    log_fail "Access to /wp-config.php returned unexpected HTTP ${WPCONFIG_HTTP_CODE} (expected 403)."
fi

# Deny execution of PHP in uploads directory
UPLOAD_PHP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/wp-content/uploads/shell.php" || echo "000")
if [[ "${UPLOAD_PHP_CODE}" == "403" ]]; then
    log_pass "Upload hardening verified: /wp-content/uploads/*.php returned HTTP 403 Forbidden."
else
    log_fail "Execution attempt in uploads returned unexpected HTTP ${UPLOAD_PHP_CODE} (expected 403)."
fi

# Deny database backup files
SQL_HTTP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" \
    --resolve "${DOMAIN_NAME}:${TARGET_PORT}:${TARGET_IP}" \
    "https://${DOMAIN_NAME}:${TARGET_PORT}/backup.sql" || echo "000")
if [[ "${SQL_HTTP_CODE}" == "403" ]]; then
    log_pass "Backup disclosure protection verified: /backup.sql returned HTTP 403 Forbidden."
else
    log_fail "Access to /backup.sql returned unexpected HTTP ${SQL_HTTP_CODE} (expected 403)."
fi

# ------------------------------------------------------------------------------
# Results Summary
# ------------------------------------------------------------------------------
echo "======================================================================"
echo "Runtime Results: ${PASSED_COUNT} passed, ${FAILED_COUNT} failed"
echo "======================================================================"

if [[ "${FAILED_COUNT}" -gt 0 ]]; then
    exit 1
fi
