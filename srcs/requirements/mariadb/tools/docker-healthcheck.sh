#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Authenticated Healthcheck Probe
# ==============================================================================
# Verifies full application readiness:
# 1. Distinguishes active first-run bootstrap from ready state.
# 2. Confirms foreground server process and socket availability.
# 3. Authenticates using application user credentials over TCP.
# 4. Executes an authenticated SQL query against the target database.
# 5. Employs a temporary option file (0600) to keep secrets out of process args.
# ==============================================================================

set -euo pipefail

DATA_DIR="/var/lib/mysql"
MARKER_FILE="${DATA_DIR}/.init_complete"
USER_SECRET_FILE="/run/secrets/db_password"

MYSQL_DATABASE="${MYSQL_DATABASE:-wordpress}"
MYSQL_USER="${MYSQL_USER:-wordpress}"
MYSQL_HOST="${MYSQL_HOST:-127.0.0.1}"
MYSQL_PORT="${MYSQL_PORT:-3306}"

# 1. Distinguish first-run bootstrap from readiness
if [[ ! -f "${MARKER_FILE}" ]]; then
    echo "UNREADY: MariaDB database initialization or bootstrap is in progress." >&2
    exit 1
fi

# 2. Verify secret availability
if [[ ! -r "${USER_SECRET_FILE}" ]]; then
    echo "UNREADY: Database user password secret is missing or unreadable at '${USER_SECRET_FILE}'." >&2
    exit 1
fi

DB_PASSWORD=$(head -n 1 "${USER_SECRET_FILE}" | tr -d '\r\n')
if [[ -z "${DB_PASSWORD}" ]]; then
    echo "UNREADY: Database user password secret is empty." >&2
    exit 1
fi

# Escape double quotes and backslashes for option file
cnf_escape_string() {
    local val="$1"
    val="${val//\\/\\\\}"
    val="${val//\"/\\\"}"
    printf '%s' "${val}"
}

# 3. Create restricted temporary client option file
TMP_CNF=$(mktemp /tmp/healthcheck_XXXXXX.cnf)
trap 'rm -f "${TMP_CNF}"' EXIT INT TERM
chmod 600 "${TMP_CNF}"

CNF_PASSWORD=$(cnf_escape_string "${DB_PASSWORD}")

cat <<EOF > "${TMP_CNF}"
[client]
user=${MYSQL_USER}
password="${CNF_PASSWORD}"
host=${MYSQL_HOST}
port=${MYSQL_PORT}
connect_timeout=3
EOF

# Clear password variables from shell memory
unset DB_PASSWORD CNF_PASSWORD

# 4. Run authenticated administrative ping
if ! mariadb-admin --defaults-extra-file="${TMP_CNF}" ping >/dev/null 2>&1; then
    echo "UNREADY: Authenticated ping to MariaDB on ${MYSQL_HOST}:${MYSQL_PORT} failed." >&2
    exit 1
fi

# 5. Execute authenticated query against the WordPress database
if ! mariadb --defaults-extra-file="${TMP_CNF}" --database="${MYSQL_DATABASE}" -e "SELECT 1;" >/dev/null 2>&1; then
    echo "UNREADY: Authenticated query to database '${MYSQL_DATABASE}' as user '${MYSQL_USER}' failed." >&2
    exit 1
fi

# All readiness checks passed
exit 0
