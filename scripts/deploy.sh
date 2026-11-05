#!/usr/bin/env bash
# ==============================================================================
# Inception Safe Synchronization Script
# Deploys allowlisted project source files from Ubuntu to the Debian VM.
#
# Target: paalexan@inception:/home/paalexan/inception
#
# Safety guarantees:
# - Strictly uses SSH and rsync (no sudo).
# - Validates remote host identity (Debian 12 Bookworm, paalexan@inception).
# - Enforces authorized remote user 'paalexan' across both SSH and rsync destinations.
# - Allowlist-based file transfer (Makefile, docs, srcs, scripts, etc.).
# - Excludes .git metadata, all .env variants (except .env.example), and secret material.
# - Allows legitimate source scripts containing words like secret or credential.
# - Preserves remote files by default (no --delete).
# - Never syncs Docker persistent data (/home/paalexan/data).
# - Does not follow symlinks into unrelated directories.
# ==============================================================================

set -euo pipefail

# Script directory and repository root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Target configuration
AUTHORIZED_USER="paalexan"
REMOTE_HOST="${INCEPTION_HOST:-inception}"
REMOTE_USER="${INCEPTION_USER:-${AUTHORIZED_USER}}"
REMOTE_DIR="/home/paalexan/inception"

# Flags
DRY_RUN=0

print_usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Synchronize Inception project source files to the Debian execution VM.

Options:
  -n, --dry-run   Perform a trial run with no changes made
  -h, --help      Display this help message and exit

Environment variables:
  INCEPTION_HOST  SSH host alias or address (default: inception)
  INCEPTION_USER  Remote SSH username (strictly: paalexan)
EOF
}

# Parse options
while [[ $# -gt 0 ]]; do
    case "$1" in
        -n|--dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            print_usage
            exit 0
            ;;
        *)
            echo "Error: Unknown argument: $1" >&2
            print_usage >&2
            exit 1
            ;;
    esac
done

# Verify repository root integrity
if [[ ! -f "${REPO_ROOT}/Makefile" ]] || [[ ! -d "${REPO_ROOT}/srcs" ]]; then
    echo "Error: Invalid repository root at ${REPO_ROOT}" >&2
    exit 1
fi

# Strictly enforce authorized remote user before any network operation
if [[ "${REMOTE_USER}" != "${AUTHORIZED_USER}" ]]; then
    echo "Error: Unauthorized remote user '${REMOTE_USER}'. Only '${AUTHORIZED_USER}' is permitted." >&2
    exit 1
fi

SSH_DESTINATION="${REMOTE_USER}@${REMOTE_HOST}"

# Verify remote target boundary
if [[ "${REMOTE_DIR}" != "/home/paalexan/inception" ]]; then
    echo "Error: Target directory must strictly be /home/paalexan/inception" >&2
    exit 1
fi

echo "==> Verifying SSH connectivity to ${SSH_DESTINATION}..."
if ! ssh -q -o BatchMode=yes -o ConnectTimeout=5 "${SSH_DESTINATION}" "true" 2>/dev/null; then
    echo "Error: Cannot reach destination '${SSH_DESTINATION}' via SSH." >&2
    echo "Ensure the Debian VM is running and SSH access is configured." >&2
    exit 1
fi

echo "==> Verifying remote target identity on ${SSH_DESTINATION}..."
REMOTE_ID_OUTPUT=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "${SSH_DESTINATION}" \
    'printf "HOST=%s\nUSER=%s\n" "$(hostname)" "$(whoami)"; grep -E "^(ID|VERSION_ID|VERSION_CODENAME)=" /etc/os-release' 2>/dev/null) || {
    echo "Error: Failed to retrieve remote host identity from '${SSH_DESTINATION}'." >&2
    exit 1
}

ACTUAL_HOST=$(echo "${REMOTE_ID_OUTPUT}" | grep '^HOST=' | cut -d= -f2- | tr -d '\r')
ACTUAL_USER=$(echo "${REMOTE_ID_OUTPUT}" | grep '^USER=' | cut -d= -f2- | tr -d '\r')
ACTUAL_ID=$(echo "${REMOTE_ID_OUTPUT}" | grep '^ID=' | cut -d= -f2- | tr -d '"\r')
ACTUAL_VERSION_ID=$(echo "${REMOTE_ID_OUTPUT}" | grep '^VERSION_ID=' | cut -d= -f2- | tr -d '"\r')
ACTUAL_CODENAME=$(echo "${REMOTE_ID_OUTPUT}" | grep '^VERSION_CODENAME=' | cut -d= -f2- | tr -d '"\r')

if [[ "${ACTUAL_HOST}" != "inception" ]]; then
    echo "Error: Remote hostname '${ACTUAL_HOST}' does not match expected 'inception'." >&2
    exit 1
fi

if [[ "${ACTUAL_USER}" != "${AUTHORIZED_USER}" ]]; then
    echo "Error: Remote user '${ACTUAL_USER}' does not match authorized '${AUTHORIZED_USER}'." >&2
    exit 1
fi

if [[ "${ACTUAL_ID}" != "debian" ]] || [[ "${ACTUAL_VERSION_ID}" != "12" && "${ACTUAL_CODENAME}" != "bookworm" ]]; then
    echo "Error: Remote OS '${ACTUAL_ID} ${ACTUAL_VERSION_ID}' (${ACTUAL_CODENAME}) is not Debian 12 Bookworm." >&2
    exit 1
fi

echo "==> Target identity verified: ${SSH_DESTINATION} (Debian ${ACTUAL_VERSION_ID} ${ACTUAL_CODENAME})"

echo "==> Ensuring remote directory exists: ${REMOTE_DIR}..."
if [[ ${DRY_RUN} -eq 0 ]]; then
    ssh -o BatchMode=yes -o ConnectTimeout=5 "${SSH_DESTINATION}" "mkdir -p '${REMOTE_DIR}'"
fi

# Define project allowlist (relative to REPO_ROOT)
ALLOWLIST=(
    "Makefile"
    "README.md"
    "USER_DOC.md"
    "DEV_DOC.md"
    ".gitignore"
    "docs"
    "srcs"
    "scripts"
    "tests"
)

# Validate that all allowlisted items exist locally
VALIDATED_ITEMS=()
for item in "${ALLOWLIST[@]}"; do
    if [[ -e "${REPO_ROOT}/${item}" ]]; then
        VALIDATED_ITEMS+=("${item}")
    else
        echo "Warning: Allowlisted item not found locally: ${item}" >&2
    fi
done

if [[ ${#VALIDATED_ITEMS[@]} -eq 0 ]]; then
    echo "Error: No allowlisted project files found to synchronize." >&2
    exit 1
fi

# Build rsync filter and exclude list:
# 1. Include the template .env.example
# 2. Exclude all other .env files and variants (.env, .env.local, .env.production, etc.)
# 3. Exclude secrets directory, private keys, certificates, password text files, and Git metadata
# Note: Legitimate source files containing words like 'secret' or 'credential' are NOT excluded.
FILTER_RULES=(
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

# Build rsync command
RSYNC_CMD=(
    rsync
    -rtv
    --no-owner
    --no-group
    --links
    --safe-links
    -e "ssh -o BatchMode=yes -o ConnectTimeout=10"
    "${FILTER_RULES[@]}"
)

if [[ ${DRY_RUN} -eq 1 ]]; then
    RSYNC_CMD+=(--dry-run)
    echo "==> Running synchronization in DRY-RUN mode..."
else
    echo "==> Synchronizing project files to ${SSH_DESTINATION}:${REMOTE_DIR}/..."
fi

cd "${REPO_ROOT}"
"${RSYNC_CMD[@]}" "${VALIDATED_ITEMS[@]}" "${SSH_DESTINATION}:${REMOTE_DIR}/"

if [[ ${DRY_RUN} -eq 1 ]]; then
    echo "==> Dry-run completed successfully. No remote files were modified."
else
    echo "==> Synchronization completed successfully."
fi
