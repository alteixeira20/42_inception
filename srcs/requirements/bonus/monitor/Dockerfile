FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        monit \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/monit \
    && rm -f /etc/monit/conf-enabled/*

COPY conf/monitrc /etc/monit/monitrc

RUN chmod 600 /etc/monit/monitrc

CMD ["monit", "-I", "-c", "/etc/monit/monitrc"]
