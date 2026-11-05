#!/bin/sh
# ==============================================================================
# Inception NGINX Entrypoint Script
# Validates secrets, verifies configuration, and executes NGINX in foreground.
# ==============================================================================

set -eu

CERT_FILE="${TLS_CERT_FILE:-/run/secrets/tls_cert}"
KEY_FILE="${TLS_KEY_FILE:-/run/secrets/tls_key}"

# Allow interactive debugging shells without failing immediately on secrets
if [ "$#" -gt 0 ]; then
    case "$1" in
        sh|bash|/bin/sh|/bin/bash)
            exec "$@"
            ;;
    esac
fi

echo "[nginx-entrypoint] Initializing NGINX TLS reverse proxy service..."

# ------------------------------------------------------------------------------
# 1. Validate TLS Certificate Secret
# ------------------------------------------------------------------------------
if [ ! -f "${CERT_FILE}" ]; then
    echo "[nginx-entrypoint] FATAL: TLS certificate not found at ${CERT_FILE}" >&2
    echo "[nginx-entrypoint] Ensure Docker Compose secret 'tls_cert' is properly mounted." >&2
    exit 1
fi

if [ ! -s "${CERT_FILE}" ]; then
    echo "[nginx-entrypoint] FATAL: TLS certificate file at ${CERT_FILE} is empty" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# 2. Validate TLS Private Key Secret
# ------------------------------------------------------------------------------
if [ ! -f "${KEY_FILE}" ]; then
    echo "[nginx-entrypoint] FATAL: TLS private key not found at ${KEY_FILE}" >&2
    echo "[nginx-entrypoint] Ensure Docker Compose secret 'tls_key' is properly mounted." >&2
    exit 1
fi

if [ ! -s "${KEY_FILE}" ]; then
    echo "[nginx-entrypoint] FATAL: TLS private key file at ${KEY_FILE} is empty" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# 3. Optional OpenSSL X.509 Format & Private Key Verification
# ------------------------------------------------------------------------------
if command -v openssl >/dev/null 2>&1; then
    if ! openssl x509 -in "${CERT_FILE}" -noout 2>/dev/null; then
        echo "[nginx-entrypoint] FATAL: File at ${CERT_FILE} is not a valid X.509 certificate" >&2
        exit 1
    fi
    if ! openssl pkey -in "${KEY_FILE}" -noout 2>/dev/null; then
        echo "[nginx-entrypoint] FATAL: File at ${KEY_FILE} is not a valid private key" >&2
        exit 1
    fi
fi

# ------------------------------------------------------------------------------
# 4. Verify NGINX Configuration Syntax
# ------------------------------------------------------------------------------
echo "[nginx-entrypoint] Testing NGINX configuration syntax..."
if ! nginx -t -q 2>&1; then
    echo "[nginx-entrypoint] FATAL: NGINX configuration syntax check failed:" >&2
    nginx -t
    exit 1
fi
echo "[nginx-entrypoint] Configuration syntax validated successfully."

# ------------------------------------------------------------------------------
# 5. Hand Over Execution to NGINX in Foreground (PID 1 via exec)
# ------------------------------------------------------------------------------
echo "[nginx-entrypoint] Executing NGINX in foreground..."
exec "$@"
