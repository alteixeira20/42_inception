#!/usr/bin/env bash
# ==============================================================================
# Inception WordPress and PHP-FPM Entrypoint
# Debian 12 Bookworm / PHP 8.2 / WordPress 7.1.4 / WP-CLI 2.12.0
# ==============================================================================

set -euo pipefail

# Export WP-CLI flag to prevent root user warnings
export WP_CLI_ALLOW_ROOT=1

# Standardized logging
log_info() {
    echo "[wordpress-init] [INFO] $1"
}

log_warn() {
    echo "[wordpress-init] [WARN] $1" >&2
}

log_error() {
    echo "[wordpress-init] [ERROR] $1" >&2
}

# Paths and Defaults
WP_PATH="${WP_PATH:-/var/www/html}"
WP_STAGE_PATH="${WP_STAGE_PATH:-/usr/src/wordpress}"
RUN_PHP_DIR="${RUN_PHP_DIR:-/run/php}"

# Runtime secret storage directory (dedicated tmpfs mount)
if [[ -n "${WORDPRESS_RUNTIME_SECRET_DIR:-}" ]]; then
    RUNTIME_SECRET_DIR="$WORDPRESS_RUNTIME_SECRET_DIR"
elif [[ -n "${RUNTIME_SECRET_DIR:-}" ]]; then
    RUNTIME_SECRET_DIR="$RUNTIME_SECRET_DIR"
elif [[ -n "${RUN_PHP_DIR:-}" && "$RUN_PHP_DIR" != "/run/php" ]]; then
    RUNTIME_SECRET_DIR="${RUN_PHP_DIR}/secrets"
else
    RUNTIME_SECRET_DIR="/run/secrets/runtime"
fi
export WORDPRESS_RUNTIME_SECRET_DIR="$RUNTIME_SECRET_DIR"

# Runtime secret file locations
DB_PASSWORD_FILE="${DB_PASSWORD_FILE:-/run/secrets/db_password}"
WP_ADMIN_PASSWORD_FILE="${WP_ADMIN_PASSWORD_FILE:-/run/secrets/wp_admin_password}"
WP_USER_PASSWORD_FILE="${WP_USER_PASSWORD_FILE:-/run/secrets/wp_user_password}"

# Environment configuration
MYSQL_HOST="${MYSQL_HOST:-mariadb:3306}"
MYSQL_DATABASE="${MYSQL_DATABASE:-wordpress}"
MYSQL_USER="${MYSQL_USER:-wordpress}"
DOMAIN_NAME="${DOMAIN_NAME:-paalexan.42.fr}"
WP_TITLE="${WP_TITLE:-Inception}"
WP_ADMIN_USER="${WP_ADMIN_USER:-operator}"
WP_USER="${WP_USER:-paalexan}"
WP_ADMIN_EMAIL="${WP_ADMIN_EMAIL:-${WP_ADMIN_USER}@${DOMAIN_NAME}}"
WP_USER_EMAIL="${WP_USER_EMAIL:-${WP_USER}@${DOMAIN_NAME}}"
WP_USER_ROLE="${WP_USER_ROLE:-subscriber}"

DB_WAIT_RETRIES="${DB_WAIT_RETRIES:-30}"
DB_WAIT_SLEEP="${DB_WAIT_SLEEP:-2}"

export MYSQL_HOST MYSQL_DATABASE MYSQL_USER DOMAIN_NAME WP_TITLE \
       WP_ADMIN_USER WP_USER WP_ADMIN_EMAIL WP_USER_EMAIL WP_USER_ROLE \
       DB_WAIT_RETRIES DB_WAIT_SLEEP

# If command starts with an option flag, prepend php-fpm8.2
if [[ "${1#-}" != "$1" ]]; then
    set -- php-fpm8.2 "$@"
fi

# Only perform full WordPress setup if starting PHP-FPM
if [[ "$(basename "$1")" == "php-fpm"* ]]; then
    log_info "Starting WordPress container initialization..."

    # 1. Validation: Administrator username check
    # 42 Inception subject rule: admin username must not contain 'admin' (case-insensitive)
    if echo "$WP_ADMIN_USER" | grep -qi "admin"; then
        log_error "Administrator username '$WP_ADMIN_USER' contains the forbidden substring 'admin'."
        exit 1
    fi

    # Ensure admin and secondary users are distinct
    if [[ "$WP_ADMIN_USER" == "$WP_USER" ]]; then
        log_error "WP_ADMIN_USER and WP_USER cannot have identical usernames ('$WP_ADMIN_USER')."
        exit 1
    fi

    # 2. Validation: Database password secret file existence
    if [[ ! -r "$DB_PASSWORD_FILE" ]]; then
        log_error "Database password secret file '$DB_PASSWORD_FILE' is not readable or missing."
        exit 1
    fi

    if [[ ! -s "$DB_PASSWORD_FILE" ]]; then
        log_error "Database password secret file '$DB_PASSWORD_FILE' is empty."
        exit 1
    fi

    # 3. Security Boundary Validation: Runtime secret directory vs persistent volume
    # Prevent accidental persistence of runtime credentials inside the WordPress named volume.
    mkdir -p "$WP_PATH"
    mkdir -p "$WORDPRESS_RUNTIME_SECRET_DIR"
    resolved_wp="$(cd "$WP_PATH" 2>/dev/null && pwd -P || echo "$WP_PATH")"
    resolved_sec="$(cd "$WORDPRESS_RUNTIME_SECRET_DIR" 2>/dev/null && pwd -P || echo "$WORDPRESS_RUNTIME_SECRET_DIR")"
    if [[ "$resolved_sec" == "$resolved_wp" || "$resolved_sec" == "$resolved_wp"/* ]]; then
        log_error "Security boundary violation: Runtime secret directory '$WORDPRESS_RUNTIME_SECRET_DIR' cannot reside inside persistent volume '$WP_PATH'."
        exit 1
    fi

    # Ensure PHP runtime directory exists for PHP-FPM socket and pid
    if ! mkdir -p "$RUN_PHP_DIR"; then
        log_error "Failed to create PHP runtime directory '$RUN_PHP_DIR'."
        exit 1
    fi
    if ! chown www-data:www-data "$RUN_PHP_DIR"; then
        log_error "Failed to set ownership on PHP runtime directory '$RUN_PHP_DIR'."
        exit 1
    fi
    if ! chmod 755 "$RUN_PHP_DIR"; then
        log_error "Failed to set permissions on PHP runtime directory '$RUN_PHP_DIR'."
        exit 1
    fi

    # Ensure runtime secret directory exists with strict mode 0700 owned by www-data:www-data.
    # Unrelated users cannot traverse or inspect files within this directory.
    if ! chown www-data:www-data "$WORDPRESS_RUNTIME_SECRET_DIR"; then
        log_error "Failed to set ownership (www-data:www-data) on runtime secret directory '$WORDPRESS_RUNTIME_SECRET_DIR'."
        exit 1
    fi
    if ! chmod 700 "$WORDPRESS_RUNTIME_SECRET_DIR"; then
        log_error "Failed to set permissions (0700) on runtime secret directory '$WORDPRESS_RUNTIME_SECRET_DIR'."
        exit 1
    fi

    # Inspect filesystem backing without relying on assumptions about /run behavior.
    # Validate that storage is memory-backed (tmpfs/ramfs).
    fs_type=$(stat -f -c %T "$WORDPRESS_RUNTIME_SECRET_DIR" 2>/dev/null || true)
    if [[ -n "$fs_type" && "$fs_type" != "tmpfs" && "$fs_type" != "ramfs" ]]; then
        if [[ "${REQUIRE_TMPFS:-0}" == "1" ]]; then
            log_error "Runtime secret directory '$WORDPRESS_RUNTIME_SECRET_DIR' is on non-memory filesystem '$fs_type'. Memory-backed tmpfs mount is required."
            exit 1
        else
            log_warn "Runtime secret directory '$WORDPRESS_RUNTIME_SECRET_DIR' is on '$fs_type' (expected tmpfs/ramfs). Ensure explicit tmpfs mount is configured in Compose."
        fi
    fi

    # Stage database secret in memory-backed runtime directory for www-data workers.
    # Host secrets mounted with 0600 or restricted host UID are not directly readable by www-data.
    # Staged copy is owned by www-data with mode 0400 so workers can read it while other users cannot.
    RUNTIME_DB_PASSWORD_FILE="${WORDPRESS_RUNTIME_SECRET_DIR}/db_password"
    if ! cp -f "$DB_PASSWORD_FILE" "$RUNTIME_DB_PASSWORD_FILE"; then
        log_error "Failed to copy database secret to runtime secret file '$RUNTIME_DB_PASSWORD_FILE'."
        exit 1
    fi
    if ! chown www-data:www-data "$RUNTIME_DB_PASSWORD_FILE"; then
        log_error "Failed to set ownership (www-data:www-data) on runtime secret file '$RUNTIME_DB_PASSWORD_FILE'."
        exit 1
    fi
    if ! chmod 400 "$RUNTIME_DB_PASSWORD_FILE"; then
        log_error "Failed to set mode (0400) on runtime secret file '$RUNTIME_DB_PASSWORD_FILE'."
        exit 1
    fi

    # Verify runtime secret file ownership and permissions explicitly
    actual_perm=$(stat -c "%a" "$RUNTIME_DB_PASSWORD_FILE" 2>/dev/null || stat -f "%Lp" "$RUNTIME_DB_PASSWORD_FILE" 2>/dev/null || true)
    if [[ -n "$actual_perm" && "$actual_perm" != "400" ]]; then
        log_error "Runtime secret file '$RUNTIME_DB_PASSWORD_FILE' mode is '$actual_perm' (expected 400)."
        exit 1
    fi

    export DB_PASSWORD_FILE="$RUNTIME_DB_PASSWORD_FILE"

    # 4. First-run population of persistent WordPress volume
    mkdir -p "$WP_PATH"
    if [[ -d "$WP_STAGE_PATH" ]]; then
        if [[ ! -f "$WP_PATH/wp-includes/version.php" ]]; then
            log_info "Populating persistent volume at $WP_PATH from image staging..."
            cp -a -n "$WP_STAGE_PATH/." "$WP_PATH/"
        else
            log_info "WordPress core files already detected in persistent volume."
            # Non-destructive sync for any missing core files without clobbering existing user files
            cp -a -n "$WP_STAGE_PATH/." "$WP_PATH/" || true
        fi
    else
        log_warn "Staging directory $WP_STAGE_PATH not found; relying on pre-existing volume content."
    fi

    # 5. Database readiness check with authenticated query and bounded retries
    log_info "Waiting for MariaDB at $MYSQL_HOST to be ready and accept credentials..."
    db_ready=0
    temp_err=$(mktemp)
    trap 'rm -f "$temp_err"' EXIT

    for ((attempt=1; attempt<=DB_WAIT_RETRIES; attempt++)); do
        if php -r '
            $host = getenv("MYSQL_HOST") ?: "mariadb:3306";
            $db   = getenv("MYSQL_DATABASE") ?: "wordpress";
            $user = getenv("MYSQL_USER") ?: "wordpress";
            $pass_file = getenv("DB_PASSWORD_FILE") ?: "/run/secrets/db_password";
            $pass = file_exists($pass_file) ? trim(file_get_contents($pass_file)) : "";

            $parts = explode(":", $host);
            $hostname = $parts[0];
            $port = isset($parts[1]) ? (int)$parts[1] : 3306;

            try {
                $dsn = "mysql:host={$hostname};port={$port};dbname={$db};charset=utf8mb4";
                $pdo = new PDO($dsn, $user, $pass, [
                    PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                    PDO::ATTR_TIMEOUT => 3,
                ]);
                $stmt = $pdo->query("SELECT 1");
                if ($stmt && $stmt->fetchColumn() == 1) {
                    exit(0);
                }
                exit(1);
            } catch (Throwable $e) {
                $msg = $e->getMessage();
                if ($pass !== "") {
                    $msg = str_replace($pass, "***", $msg);
                }
                fwrite(STDERR, $msg . "\n");
                exit(1);
            }
        ' 2>"$temp_err"; then
            db_ready=1
            log_info "Database connection to MariaDB verified successfully."
            break
        fi

        last_err=$(cat "$temp_err" 2>/dev/null | tr -d '\n' || echo "Unknown error")
        log_warn "Database check attempt $attempt/$DB_WAIT_RETRIES failed ($last_err). Retrying in ${DB_WAIT_SLEEP}s..."
        sleep "$DB_WAIT_SLEEP"
    done

    if [[ "$db_ready" -ne 1 ]]; then
        log_error "Database connection failed after $DB_WAIT_RETRIES attempts. Aborting startup."
        rm -f "$temp_err"
        trap - EXIT
        exit 1
    fi
    rm -f "$temp_err"
    trap - EXIT

    # 6. WordPress configuration generation
    if [[ ! -f "$WP_PATH/wp-config.php" ]]; then
        log_info "Generating initial wp-config.php..."
        wp config create \
            --path="$WP_PATH" \
            --dbname="$MYSQL_DATABASE" \
            --dbuser="$MYSQL_USER" \
            --dbhost="$MYSQL_HOST" \
            --dbprefix="wp_" \
            --skip-check \
            --allow-root

        # Configure dynamic runtime resolution of DB_PASSWORD from secret file
        wp config set DB_PASSWORD \
            "file_exists(getenv('DB_PASSWORD_FILE') ?: '${WORDPRESS_RUNTIME_SECRET_DIR}/db_password') ? trim(file_get_contents(getenv('DB_PASSWORD_FILE') ?: '${WORDPRESS_RUNTIME_SECRET_DIR}/db_password')) : (file_exists('/run/secrets/runtime/db_password') ? trim(file_get_contents('/run/secrets/runtime/db_password')) : (file_exists('/run/php/.db_password') ? trim(file_get_contents('/run/php/.db_password')) : (file_exists('/run/secrets/db_password') ? trim(file_get_contents('/run/secrets/db_password')) : '')))" \
            --raw \
            --path="$WP_PATH" \
            --allow-root

        # Ensure direct filesystem operations without FTP prompt
        wp config set FS_METHOD 'direct' \
            --path="$WP_PATH" \
            --allow-root

        log_info "wp-config.php created with dynamic secret resolution and direct filesystem method."
    else
        log_info "wp-config.php already present. Preserving existing configuration."
    fi

    # 7. WordPress core installation guard
    if ! wp core is-installed --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
        log_info "WordPress core is not installed. Performing core installation..."

        if [[ ! -r "$WP_ADMIN_PASSWORD_FILE" || ! -s "$WP_ADMIN_PASSWORD_FILE" ]]; then
            log_error "Admin password file '$WP_ADMIN_PASSWORD_FILE' is missing, unreadable, or empty."
            exit 1
        fi

        # Pass password via stdin redirection to --prompt=admin_password to keep credentials out of process arguments
        wp core install \
            --path="$WP_PATH" \
            --url="https://${DOMAIN_NAME}" \
            --title="${WP_TITLE}" \
            --admin_user="${WP_ADMIN_USER}" \
            --admin_email="${WP_ADMIN_EMAIL}" \
            --prompt=admin_password \
            --skip-email \
            --quiet \
            --allow-root < "$WP_ADMIN_PASSWORD_FILE" >/dev/null

        if ! wp core is-installed --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
            log_error "WordPress core installation failed to complete successfully."
            exit 1
        fi

        log_info "WordPress core installation completed successfully."
    else
        log_info "WordPress core is already installed. Preserving existing installation."
    fi

    # 8. Administrator account verification and provisioning guard
    if ! wp user get "$WP_ADMIN_USER" --field=ID --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
        log_info "Administrator account '$WP_ADMIN_USER' missing. Creating..."
        if [[ ! -r "$WP_ADMIN_PASSWORD_FILE" || ! -s "$WP_ADMIN_PASSWORD_FILE" ]]; then
            log_error "Admin password file '$WP_ADMIN_PASSWORD_FILE' is missing, unreadable, or empty."
            exit 1
        fi

        wp user create \
            "$WP_ADMIN_USER" \
            "$WP_ADMIN_EMAIL" \
            --path="$WP_PATH" \
            --role=administrator \
            --prompt=user_pass \
            --quiet \
            --allow-root < "$WP_ADMIN_PASSWORD_FILE" >/dev/null

        log_info "Administrator '$WP_ADMIN_USER' created successfully."
    else
        log_info "Administrator '$WP_ADMIN_USER' already exists. Preserving credentials."
    fi

    # 9. Secondary user verification and provisioning guard
    if ! wp user get "$WP_USER" --field=ID --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
        log_info "Secondary user '$WP_USER' missing. Creating with role '$WP_USER_ROLE'..."
        if [[ ! -r "$WP_USER_PASSWORD_FILE" || ! -s "$WP_USER_PASSWORD_FILE" ]]; then
            log_error "User password file '$WP_USER_PASSWORD_FILE' is missing, unreadable, or empty."
            exit 1
        fi

        wp user create \
            "$WP_USER" \
            "$WP_USER_EMAIL" \
            --path="$WP_PATH" \
            --role="$WP_USER_ROLE" \
            --prompt=user_pass \
            --quiet \
            --allow-root < "$WP_USER_PASSWORD_FILE" >/dev/null

        log_info "Secondary user '$WP_USER' created successfully with role '$WP_USER_ROLE'."
    else
        log_info "Secondary user '$WP_USER' already exists. Preserving credentials."
    fi

    # 10. File permissions and ownership enforcement
    log_info "Setting secure directory permissions and www-data ownership..."
    if ! chown -R www-data:www-data "$WP_PATH"; then
        log_error "Failed to set www-data ownership on '$WP_PATH'."
        exit 1
    fi
    # Preserve uploads permissions and ACLs shared with the FTP service.
    # chmod on uploads would reset the FTP user's effective ACL mask.
    # Apply standard permissions to the rest of WordPress.
    find "$WP_PATH" -path "$WP_PATH/wp-content/uploads" -prune -o \
        -type d -exec chmod 755 {} +
    find "$WP_PATH" -path "$WP_PATH/wp-content/uploads" -prune -o \
        -type f -exec chmod 644 {} +
    if [[ -f "$WP_PATH/wp-config.php" ]]; then
        if ! chmod 640 "$WP_PATH/wp-config.php"; then
            log_error "Failed to set permissions (0640) on '$WP_PATH/wp-config.php'."
            exit 1
        fi
        if ! chown www-data:www-data "$WP_PATH/wp-config.php"; then
            log_error "Failed to set ownership on '$WP_PATH/wp-config.php'."
            exit 1
        fi
    fi

    # Redis object cache initialization (bonus).
    # Existing WordPress content and credentials are preserved.
    if [[ "${REDIS_CACHE_ENABLED:-0}" == "1" ]]; then
        redis_host="${REDIS_HOST:-redis}"
        log_info "Configuring Redis object caching..."

        wp config set WP_REDIS_HOST "$redis_host" \
            --type=constant --path="$WP_PATH" --allow-root >/dev/null

        wp config set WP_REDIS_PORT 6379 \
            --raw --type=constant --path="$WP_PATH" --allow-root >/dev/null

        # Keep WordPress available when the Redis cache is unreachable.
        wp config set WP_REDIS_GRACEFUL true \
            --raw --type=constant --path="$WP_PATH" --allow-root >/dev/null

        if ! wp plugin is-installed redis-cache \
            --path="$WP_PATH" --allow-root; then
            log_error "Redis Object Cache plugin is missing from the staged WordPress installation."
            exit 1
        fi

        wp plugin activate redis-cache \
            --path="$WP_PATH" --allow-root >/dev/null

        # Redis availability is checked before enabling the cache drop-in.
        if php -r '
            $redis = new Redis();
            try {
                $redis->connect(getenv("REDIS_HOST") ?: "redis", 6379, 2);
                exit($redis->ping() ? 0 : 1);
            } catch (Throwable $e) {
                exit(1);
            }
        '; then
            if [[ ! -e "$WP_PATH/wp-content/object-cache.php" ]]; then
                wp redis enable --path="$WP_PATH" --allow-root
                log_info "Redis object-cache drop-in enabled."
            else
                log_info "Object-cache drop-in already exists; preserving it."
            fi
        else
            log_warn "Redis unavailable; WordPress will start without enabling a new cache drop-in."
        fi
    fi

    log_info "WordPress initialization complete. Handing over to PHP-FPM..."
fi

# Execute process as PID 1
exec "$@"
