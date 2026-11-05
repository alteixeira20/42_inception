# ==============================================================================
# Inception WordPress and PHP-FPM Service
# Base image: Debian 12 Bookworm (minimal)
# PHP 8.2 / WordPress 7.1.4 / WP-CLI 2.12.0
# ==============================================================================

FROM debian:bookworm-slim

# Prevent interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive

# Pin upstream versions and integrity checksums
ENV WORDPRESS_VERSION=7.1.4
ENV WORDPRESS_SHA256=881e53a4681ff2cd911651b11cccdede5ae477ddf0765af5d6a1a8b219a1d835
ENV WP_CLI_VERSION=2.12.0
ENV WP_CLI_SHA256=ce34ddd838f7351d6759068d09793f26755463b4a4610a5a5c0a97b68220d85c

# Install PHP 8.2, PHP extensions, MariaDB client, and tools
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    tar \
    mariadb-client \
    php8.2-fpm \
    php8.2-mysql \
    php8.2-curl \
    php8.2-gd \
    php8.2-intl \
    php8.2-mbstring \
    php8.2-xml \
    php8.2-zip \
    php8.2-bcmath \
    php8.2-imagick \
    php8.2-redis \
    unzip \
    && rm -rf /var/lib/apt/lists/*

# Download and verify WordPress core, extract to staging directory
RUN mkdir -p /usr/src/wordpress /var/www/html /run/php /run/secrets/runtime \
    && curl -fsSL -o /tmp/wordpress.tar.gz "https://downloads.wordpress.org/release/wordpress-${WORDPRESS_VERSION}.tar.gz" \
    && echo "${WORDPRESS_SHA256}  /tmp/wordpress.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/wordpress.tar.gz -C /usr/src/ \
    && rm -f /tmp/wordpress.tar.gz

# Stage verified Redis Object Cache plugin in the image.
# The WordPress entrypoint copies staged files into the named volume.
RUN curl -fsSL -o /tmp/redis-cache.zip \
        "https://downloads.wordpress.org/plugin/redis-cache.3.0.0.zip" \
    && echo "7a03342d3defbe94cac8d0470b42dc1a1c34331b19c47205df20ceccd3c8f54a  /tmp/redis-cache.zip" | sha256sum -c - \
    && mkdir -p /usr/src/wordpress/wp-content/plugins \
    && unzip -q /tmp/redis-cache.zip -d /usr/src/wordpress/wp-content/plugins \
    && rm -f /tmp/redis-cache.zip

# Download and verify WP-CLI phar
RUN curl -fsSL -o /usr/local/bin/wp "https://github.com/wp-cli/wp-cli/releases/download/v${WP_CLI_VERSION}/wp-cli-${WP_CLI_VERSION}.phar" \
    && echo "${WP_CLI_SHA256}  /usr/local/bin/wp" | sha256sum -c - \
    && chmod +x /usr/local/bin/wp

# Copy PHP-FPM pool configuration and entrypoint script
COPY conf/www.conf /etc/php/8.2/fpm/pool.d/www.conf
COPY tools/entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# Set ownership and secure permissions for application and runtime secret paths
RUN chown -R www-data:www-data /usr/src/wordpress /var/www/html /run/php /run/secrets/runtime \
    && chmod 700 /run/secrets/runtime

# Target working directory
WORKDIR /var/www/html

# Expose PHP-FPM FastCGI TCP port (internal to application network)
EXPOSE 9000

# Set entrypoint and default foreground command
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["php-fpm8.2", "-F"]
