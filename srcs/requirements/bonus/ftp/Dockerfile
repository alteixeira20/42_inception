FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        proftpd-core \
        proftpd-mod-crypto \
        acl \
        passwd \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -u 2001 -M -d /srv/wordpress \
        -s /usr/sbin/nologin ftpuser \
    && mkdir -p /srv/wordpress /run/proftpd \
    && rm -rf /var/lib/apt/lists/*

COPY conf/proftpd.conf /etc/proftpd/proftpd.conf
COPY tools/entrypoint.sh /usr/local/bin/ftp-entrypoint.sh

RUN chmod 755 /usr/local/bin/ftp-entrypoint.sh

EXPOSE 21 21100-21109

ENTRYPOINT ["/usr/local/bin/ftp-entrypoint.sh"]
CMD ["proftpd", "-n", "-c", "/etc/proftpd/proftpd.conf"]
