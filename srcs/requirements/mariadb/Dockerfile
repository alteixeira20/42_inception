# ==============================================================================
# Inception MariaDB Service Dockerfile
# Base: Debian 12 Bookworm (minimal)
# ==============================================================================

FROM debian:bookworm-slim

# Prevent interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive

# Install MariaDB server and client utilities from official Debian repositories
RUN apt-get update && apt-get install -y --no-install-recommends \
    mariadb-server \
    mariadb-client \
    procps \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && rm -rf /var/lib/mysql/* /var/run/mysqld/* \
    && mkdir -p /var/lib/mysql /run/mysqld /etc/mysql/mariadb.conf.d \
    && chown -R mysql:mysql /var/lib/mysql /run/mysqld \
    && chmod 700 /var/lib/mysql \
    && chmod 755 /run/mysqld

# Copy custom MariaDB server configuration
COPY conf/mariadb.cnf /etc/mysql/mariadb.conf.d/50-server.cnf

# Copy entrypoint and healthcheck scripts
COPY tools/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY tools/docker-healthcheck.sh /usr/local/bin/docker-healthcheck.sh

# Ensure executability
RUN chmod 755 /usr/local/bin/entrypoint.sh /usr/local/bin/docker-healthcheck.sh

# Persistent database storage mountpoint
VOLUME ["/var/lib/mysql"]

# Expose internal database port (documentation metadata; no host port publishing)
EXPOSE 3306

# Execution entrypoint
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# Default foreground daemon command executed by PID 1
CMD ["mariadbd", "--user=mysql", "--console"]
