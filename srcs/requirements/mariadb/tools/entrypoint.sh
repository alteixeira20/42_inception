#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Entrypoint and Initialization Script
# ==============================================================================
# This script manages the lifecycle of the MariaDB container:
# 1. Validates configuration and secret inputs.
# 2. Distinguishes fresh volumes, initialized volumes, and corrupted states.
# 3. Performs secure first-run bootstrap with network access disabled.
# 4. Enforces the completion marker contract.
# 5. Executes the foreground MariaDB daemon as PID 1 via exec.
#
# Constraints:
# - No passwords in process arguments or logs.
# - No silent data overwrites.
# - No artificial keepalive loops.
# ==============================================================================

set -euo pipefail

# Directory and file locations
DATA_DIR="/var/lib/mysql"
RUN_DIR="/run/mysqld"
MARKER_FILE="${DATA_DIR}/.init_complete"

ROOT_SECRET_FILE="/run/secrets/db_root_password"
USER_SECRET_FILE="/run/secrets/db_password"

MYSQL_DATABASE="${MYSQL_DATABASE:-wordpress}"
MYSQL_USER="${MYSQL_USER:-wordpress}"

# Logging helpers
log_info() {
    echo "[mariadb-entrypoint] [INFO]  $(date -u +'%Y-%m-%dT%H:%M:%SZ') $1"
}

log_error() {
    echo "[mariadb-entrypoint] [ERROR] $(date -u +'%Y-%m-%dT%H:%M:%SZ') $1" >&2
}

# Read and validate secret from file
read_secret() {
    local secret_path="$1"
    local secret_name="$2"

    if [[ ! -f "${secret_path}" ]]; then
        log_error "Required secret '${secret_name}' not found at '${secret_path}'."
        exit 1
    fi

    if [[ ! -r "${secret_path}" ]]; then
        log_error "Required secret '${secret_name}' at '${secret_path}' is not readable."
        exit 1
    fi

    local secret_val
    secret_val=$(head -n 1 "${secret_path}" | tr -d '\r\n')

    if [[ -z "${secret_val}" ]]; then
        log_error "Required secret '${secret_name}' at '${secret_path}' is empty."
        exit 1
    fi

    printf '%s' "${secret_val}"
}

# Validate identifier format against SQL injection
validate_identifier() {
    local value="$1"
    local field_name="$2"
    local max_len="$3"

    if [[ -z "${value}" ]]; then
        log_error "Validation failed: ${field_name} cannot be empty."
        exit 1
    fi

    if [[ ${#value} -gt ${max_len} ]]; then
        log_error "Validation failed: ${field_name} length (${#value}) exceeds maximum allowed (${max_len})."
        exit 1
    fi

    if [[ ! "${value}" =~ ^[a-zA-Z0-9_]+$ ]]; then
        log_error "Validation failed: ${field_name} contains invalid characters. Only alphanumeric and underscore are allowed."
        exit 1
    fi

    # Reserved keywords check
    local lower_val
    lower_val=$(echo "${value}" | tr '[:upper:]' '[:lower:]')
    case "${lower_val}" in
        mysql|information_schema|performance_schema|sys|test)
            if [[ "${field_name}" == "MYSQL_DATABASE" ]]; then
                log_error "Validation failed: ${field_name} cannot use reserved schema name '${value}'."
                exit 1
            fi
            ;;
        root)
            if [[ "${field_name}" == "MYSQL_USER" ]]; then
                log_error "Validation failed: ${field_name} cannot use reserved username 'root'."
                exit 1
            fi
            ;;
    esac
}

# Escape special characters for SQL string literal
sql_escape_string() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e "s/'/''/g"
}

# Escape special characters for MariaDB option files (.cnf)
cnf_escape_string() {
    local val="$1"
    val="${val//\\/\\\\}"
    val="${val//\"/\\\"}"
    printf '%s' "${val}"
}

# Determine if the data directory is effectively empty
is_data_dir_empty() {
    local dir="$1"

    # Find entries other than lost+found
    local non_lost_found
    non_lost_found=$(find "${dir}" -mindepth 1 -maxdepth 1 ! -name 'lost+found' 2>/dev/null)
    if [[ -n "${non_lost_found}" ]]; then
        return 1
    fi

    # If lost+found exists, ensure it is empty
    if [[ -d "${dir}/lost+found" ]]; then
        local inside_lost_found
        inside_lost_found=$(find "${dir}/lost+found" -mindepth 1 -maxdepth 1 2>/dev/null)
        if [[ -n "${inside_lost_found}" ]]; then
            return 1
        fi
    fi

    return 0
}

# Clean shutdown handler for bootstrap daemon during interrupted startup
cleanup_bootstrap() {
    log_error "Initialization interrupted by signal. Terminating bootstrap daemon..."
    rm -f "${RUN_DIR}"/init_*.sql "${RUN_DIR}"/shutdown_*.cnf 2>/dev/null || true
    if [[ -n "${BOOTSTRAP_PID:-}" ]] && kill -0 "${BOOTSTRAP_PID}" 2>/dev/null; then
        kill -TERM "${BOOTSTRAP_PID}" 2>/dev/null || true
        wait "${BOOTSTRAP_PID}" 2>/dev/null || true
    fi
    exit 1
}

# Perform first-run database bootstrap
bootstrap_database() {
    log_info "Empty data directory detected. Starting first-run MariaDB initialization..."

    # Validate inputs
    validate_identifier "${MYSQL_DATABASE}" "MYSQL_DATABASE" 64
    validate_identifier "${MYSQL_USER}" "MYSQL_USER" 32

    # Read secrets into memory
    local db_root_password
    local db_password
    db_root_password=$(read_secret "${ROOT_SECRET_FILE}" "db_root_password")
    db_password=$(read_secret "${USER_SECRET_FILE}" "db_password")

    # Ensure run and data directories exist with strict permissions
    mkdir -p "${RUN_DIR}" "${DATA_DIR}"
    chown -R mysql:mysql "${RUN_DIR}" "${DATA_DIR}"
    chmod 755 "${RUN_DIR}"
    chmod 700 "${DATA_DIR}"

    # Initialize system tables via mariadb-install-db
    log_info "Running mariadb-install-db..."
    mariadb-install-db \
        --user=mysql \
        --datadir="${DATA_DIR}" \
        --skip-test-db \
        --auth-root-authentication-method=normal >/dev/null

    # Socket and PID paths for bootstrap daemon
    local bootstrap_socket="${RUN_DIR}/bootstrap.sock"
    local bootstrap_pid_file="${RUN_DIR}/bootstrap.pid"

    # Start temporary daemon with networking completely disabled
    log_info "Starting temporary MariaDB daemon for offline bootstrap (networking disabled)..."
    /usr/sbin/mariadbd \
        --user=mysql \
        --datadir="${DATA_DIR}" \
        --skip-networking \
        --socket="${bootstrap_socket}" \
        --pid-file="${bootstrap_pid_file}" &
    BOOTSTRAP_PID=$!

    trap cleanup_bootstrap SIGINT SIGTERM

    # Wait for bootstrap daemon socket to become responsive
    local max_attempts=60
    local attempt=0
    local ready=0
    while [[ ${attempt} -lt ${max_attempts} ]]; do
        if ! kill -0 "${BOOTSTRAP_PID}" 2>/dev/null; then
            log_error "MariaDB bootstrap daemon exited unexpectedly."
            exit 1
        fi
        if mariadb-admin --socket="${bootstrap_socket}" ping >/dev/null 2>&1; then
            ready=1
            break
        fi
        attempt=$((attempt + 1))
        sleep 0.5
    done

    if [[ ${ready} -eq 0 ]]; then
        log_error "MariaDB bootstrap daemon failed to become responsive within 30 seconds."
        kill -TERM "${BOOTSTRAP_PID}" 2>/dev/null || true
        wait "${BOOTSTRAP_PID}" 2>/dev/null || true
        exit 1
    fi

    log_info "Bootstrap daemon responsive. Applying database and account configuration..."

    # Escape passwords for SQL string literals
    local escaped_root_pw
    local escaped_user_pw
    local grant_db
    escaped_root_pw=$(sql_escape_string "${db_root_password}")
    escaped_user_pw=$(sql_escape_string "${db_password}")
    grant_db="${MYSQL_DATABASE//_/\\_}"

    # Generate secure temporary SQL file with 0600 permissions
    local init_sql
    init_sql=$(mktemp "${RUN_DIR}/init_XXXXXX.sql")
    chmod 600 "${init_sql}"
    chown mysql:mysql "${init_sql}"

    cat <<EOF > "${init_sql}"
-- Configure root credentials for local administrative access
ALTER USER 'root'@'localhost' IDENTIFIED BY '${escaped_root_pw}';

-- Create WordPress application database
CREATE DATABASE IF NOT EXISTS \`${MYSQL_DATABASE}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Create restricted application user for internal network access
CREATE USER IF NOT EXISTS '${MYSQL_USER}'@'%' IDENTIFIED BY '${escaped_user_pw}';
GRANT ALL PRIVILEGES ON \`${grant_db}\`.* TO '${MYSQL_USER}'@'%';

-- Create restricted application user for container-local access
CREATE USER IF NOT EXISTS '${MYSQL_USER}'@'localhost' IDENTIFIED BY '${escaped_user_pw}';
GRANT ALL PRIVILEGES ON \`${grant_db}\`.* TO '${MYSQL_USER}'@'localhost';

-- Remove anonymous user accounts via standard account management DDL
DROP USER IF EXISTS ''@'localhost';
DROP USER IF EXISTS ''@'127.0.0.1';
DROP USER IF EXISTS ''@'::1';
DROP USER IF EXISTS ''@'%';

-- Remove remote root access via standard account management DDL
DROP USER IF EXISTS 'root'@'%';

-- Remove test database and access rights
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';

-- Flush privilege tables
FLUSH PRIVILEGES;
EOF

    # Execute initialization SQL against local socket
    if ! mariadb --socket="${bootstrap_socket}" -u root < "${init_sql}"; then
        rm -f "${init_sql}"
        log_error "Failed to execute database initialization SQL."
        kill -TERM "${BOOTSTRAP_PID}" 2>/dev/null || true
        wait "${BOOTSTRAP_PID}" 2>/dev/null || true
        exit 1
    fi

    # Wipe SQL file containing secrets immediately after execution
    rm -f "${init_sql}"
    log_info "Database and accounts successfully provisioned."

    # Shut down bootstrap daemon safely using authenticated client configuration
    log_info "Stopping temporary bootstrap daemon..."
    local cnf_root_pw
    cnf_root_pw=$(cnf_escape_string "${db_root_password}")

    local shutdown_cnf
    shutdown_cnf=$(mktemp "${RUN_DIR}/shutdown_XXXXXX.cnf")
    chmod 600 "${shutdown_cnf}"
    chown mysql:mysql "${shutdown_cnf}"

    cat <<EOF > "${shutdown_cnf}"
[client]
user=root
password="${cnf_root_pw}"
socket=${bootstrap_socket}
EOF

    mariadb-admin --defaults-extra-file="${shutdown_cnf}" shutdown >/dev/null 2>&1 || {
        kill -TERM "${BOOTSTRAP_PID}" 2>/dev/null || true
    }
    rm -f "${shutdown_cnf}"

    # Wait for daemon process to terminate completely
    wait "${BOOTSTRAP_PID}" 2>/dev/null || true
    trap - SIGINT SIGTERM
    unset BOOTSTRAP_PID

    # Write completion marker to acknowledge successful end-to-end initialization
    cat <<EOF > "${MARKER_FILE}"
version=1
database=${MYSQL_DATABASE}
user=${MYSQL_USER}
initialized_at=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
EOF
    chmod 600 "${MARKER_FILE}"
    chown mysql:mysql "${MARKER_FILE}"

    # Clear secret variables from memory
    unset db_root_password db_password escaped_root_pw escaped_user_pw

    log_info "First-run initialization successfully completed. Completion marker recorded."
}

# Main lifecycle controller
main() {
    # Validate environment identifiers upfront for defense-in-depth across all runs
    validate_identifier "${MYSQL_DATABASE}" "MYSQL_DATABASE" 64
    validate_identifier "${MYSQL_USER}" "MYSQL_USER" 32

    # Ensure run directory exists
    mkdir -p "${RUN_DIR}"
    chown -R mysql:mysql "${RUN_DIR}"
    chmod 755 "${RUN_DIR}"

    # Verify if database volume has completed initialization
    if [[ -f "${MARKER_FILE}" ]]; then
        # Check that core system database directory also exists
        if [[ ! -d "${DATA_DIR}/mysql" ]]; then
            log_error "Inconsistent state: Completion marker '${MARKER_FILE}' exists, but system database '${DATA_DIR}/mysql' is missing."
            log_error "Database data may be corrupted. Manual intervention required."
            exit 1
        fi
        log_info "Existing initialized database detected. Skipping first-run bootstrap."
        log_info "Persistent database '${MYSQL_DATABASE}' will be served."
    else
        # Marker does not exist. Check if data directory is empty.
        if is_data_dir_empty "${DATA_DIR}"; then
            bootstrap_database
        else
            log_error "======================================================================"
            log_error "Incomplete or corrupted MariaDB data directory detected!"
            log_error "The directory '${DATA_DIR}' contains existing files, but the completion"
            log_error "marker '${MARKER_FILE}' is missing."
            log_error "Existing files will NOT be overwritten or silently deleted."
            log_error ""
            log_error "Diagnostic contents of '${DATA_DIR}':"
            find "${DATA_DIR}" -mindepth 1 -maxdepth 2 2>/dev/null | head -n 20 >&2 || true
            log_error ""
            log_error "Controlled recovery procedure:"
            log_error "  1. If you wish to inspect or recover data, attach a diagnostic container."
            log_error "  2. If MariaDB data is disposable and you want a clean re-initialization:"
            log_error "     - Stop the service: docker compose stop mariadb"
            log_error "     - Remove the MariaDB volume: docker volume rm inception_mariadb_data"
            log_error "     - Restart to re-bootstrap: docker compose up -d mariadb"
            log_error "  3. If initialization completed externally, acknowledge by running:"
            log_error "     touch ${MARKER_FILE} && chown mysql:mysql ${MARKER_FILE}"
            log_error "======================================================================"
            exit 1
        fi
    fi

    # Ensure ownership and permissions before launching foreground daemon
    chown -R mysql:mysql "${RUN_DIR}" "${DATA_DIR}"
    chmod 700 "${DATA_DIR}"

    log_info "Handing over execution to foreground MariaDB daemon (PID 1)..."

    # Execute foreground server process as PID 1
    if [[ $# -gt 0 ]]; then
        if [[ "${1:0:1}" = '-' ]]; then
            exec /usr/sbin/mariadbd --user=mysql "$@"
        else
            exec "$@"
        fi
    else
        exec /usr/sbin/mariadbd --user=mysql --console
    fi
}

main "$@"
