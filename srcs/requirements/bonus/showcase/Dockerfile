FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends nginx \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /etc/nginx/sites-enabled/default \
    && mkdir -p /run/nginx /var/www/showcase

COPY nginx.conf /etc/nginx/nginx.conf
COPY site/ /var/www/showcase/

EXPOSE 8080

CMD ["nginx", "-g", "daemon off;"]
