# Inception - NGINX TLS Reverse Proxy Service
# Base image: Debian 12 Bookworm (minimal)
FROM debian:bookworm-slim

# Prevent interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive

# Install NGINX from Debian repository along with ca-certificates and openssl
# Clean apt caches to keep image size minimal and eliminate temporary files
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        nginx \
        ca-certificates \
        openssl && \
    rm -rf /var/lib/apt/lists/* && \
    # Remove Debian default configurations to prevent unintended defaults or port 80 listeners
    rm -rf /etc/nginx/sites-enabled/default \
           /etc/nginx/sites-available/default \
           /etc/nginx/conf.d/default.conf && \
    # Link access and error logs to standard container output streams
    ln -sf /dev/stdout /var/log/nginx/access.log && \
    ln -sf /dev/stderr /var/log/nginx/error.log

# Create web root directory matching WordPress mount point
RUN mkdir -p /var/www/html && \
    chown -R www-data:www-data /var/www/html

# Copy custom NGINX configuration files and error page
COPY conf/nginx.conf /etc/nginx/nginx.conf
COPY conf/default.conf /etc/nginx/conf.d/default.conf
RUN mkdir -p /usr/share/nginx/html
COPY conf/50x.html /usr/share/nginx/html/50x.html
RUN chmod 644 /usr/share/nginx/html/50x.html

# Copy and configure entrypoint script
COPY tools/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

# Expose HTTPS port only (HTTP port 80 is strictly disallowed)
EXPOSE 443

# Entrypoint performs validation of TLS secrets and configuration before exec
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# Execute NGINX in foreground (PID 1) without artificial wrapper loops
CMD ["nginx", "-g", "daemon off;"]
