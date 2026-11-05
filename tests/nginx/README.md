# Inception M4: NGINX and TLS Test Suite

This directory contains the automated test suites for the Inception NGINX reverse proxy service and TLS infrastructure.

## Test Suites Overview

1. `test_nginx_static.sh` (Offline / Local static verification)
   - Executes directly on the development host without requiring root privileges or a running Docker daemon.
   - Validates Dockerfile architecture, base image (`debian:bookworm-slim`), package installation, cache cleanup, foreground process model (`daemon off;`), and absence of artificial loops.
   - Validates that port 80 is strictly absent from exposed ports and listen directives.
   - Performs abstract syntax and semantic parsing of `nginx.conf` and `conf.d/default.conf` using `verify_nginx_config.py`.
   - Validates TLS protocol restriction (TLS 1.2 and 1.3 only; rejection of TLS 1.0, 1.1, SSLv2, SSLv3).
   - Validates FastCGI destination (`wordpress:9000`), `SCRIPT_FILENAME`, `try_files $uri =404;`, and HTTPS scheme parameters.
   - Validates security access restrictions (dotfiles, uploads PHP denial, `wp-config.php`, backup files, `server_tokens off`).
   - Validates entrypoint secret-checking logic (aborts on missing certificate, empty certificate, or missing private key).
   - Checks repository hygiene and prevents credential leakage (`*.key`, `*.crt`, `.env`).

2. `test_nginx_runtime.sh` (Debian VM Runtime acceptance)
   - Executed on the Debian Inception VM or within the container test network.
   - Validates active TCP port binding (port 443 open, port 80 closed).
   - Probes live TLS handshakes for TLS 1.2 and TLS 1.3 via `openssl s_client`.
   - Probes rejection of obsolete TLS 1.0 and TLS 1.1 handshakes.
   - Validates X.509 certificate Common Name (CN) and Subject Alternative Name (SAN `DNS:paalexan.42.fr`).
   - Verifies HTTP response codes and WordPress routing over HTTPS.
   - Verifies security headers (`X-Frame-Options`, `X-Content-Type-Options`) and NGINX version suppression.
   - Probes access controls for hidden files, `wp-config.php`, PHP in uploads, and database dumps.

## Running Static Tests Locally

```bash
./tests/nginx/test_nginx_static.sh
```

## Running Runtime Tests on Debian VM

Once the stack is started (`make up` or `docker compose up -d`):

```bash
./tests/nginx/test_nginx_runtime.sh 127.0.0.1 paalexan.42.fr
```

Or from the host pointing to the VM IP:

```bash
./tests/nginx/test_nginx_runtime.sh 192.168.56.10 paalexan.42.fr
```
