# AGY Overnight Mission M4 Report: NGINX and TLS Implementation

**Project:** 42 School Inception v5.4
**Milestone:** M4 (NGINX, TLS, and HTTP Infrastructure)
**Branch:** `feat/inception-nginx`
**Repository Root:** `/home/alteixeira20/42Porto/42_inception-nginx`

---

## 1. Implemented Files

The following files were created and hardened exclusively within the owned service boundaries:

- `srcs/requirements/nginx/Dockerfile`: Custom Debian 12 Bookworm slim image installing NGINX from Debian repositories, cleaning APT caches, configuring log forwarding to `/dev/stdout` and `/dev/stderr`, creating `/var/www/html` with `www-data` ownership, exposing HTTPS port 443 only, and running NGINX in the foreground as PID 1 via `entrypoint.sh`.
- `srcs/requirements/nginx/.dockerignore`: Prevents private keys (`*.key`, `*.pem`), certificates (`*.crt`), environment files (`.env`), Git files, and temporary artifacts from entering the Docker build context.
- `srcs/requirements/nginx/conf/nginx.conf`: Top-level NGINX configuration defining worker process settings, disabling version disclosure (`server_tokens off;`), setting `client_max_body_size 64M;` for WordPress uploads, configuring MIME types, standard log formatting, Gzip compression, and isolating virtual host includes to `/etc/nginx/conf.d/*.conf`.
- `srcs/requirements/nginx/conf/default.conf`: Virtual host configuration strictly binding port 443 with TLS, enforcing `server_name paalexan.42.fr;`, enforcing TLS 1.2 and TLS 1.3 with modern ECDHE AEAD ciphers, setting WordPress front-controller routing (`try_files $uri $uri/ /index.php?$args;`), establishing secure FastCGI forwarding to `wordpress:9000`, securing static asset caching with explicit security headers, and placing security restrictions (upload execution denial, `wp-config.php` denial, dotfiles denial, backup file denial) in front of the generic PHP location.
- `srcs/requirements/nginx/tools/entrypoint.sh`: Executable container entrypoint validating the presence and cryptographic format of the TLS certificate and private key Docker secrets (`/run/secrets/tls_cert`, `/run/secrets/tls_key`), validating NGINX configuration syntax via `nginx -t`, and handing execution directly to NGINX via `exec "$@"` without artificial keep-alive loops.
- `tests/nginx/verify_nginx_config.py`: Static abstract syntax and semantic validator written in Python that tokenizes and parses `nginx.conf` and `default.conf`, asserting directive validity, port 443 exclusivity, protocol restrictions, FastCGI parameters, security headers, and regex location evaluation ordering.
- `tests/nginx/test_nginx_static.sh`: Comprehensive static invariant test runner executing 28 assertions covering file existence, encoding compliance (locale-independent UTF-8 byte scanning under `LC_ALL=C`), Dockerfile rules, configuration parsing, entrypoint error handling (missing/empty secrets, corrupt keys, mismatched cert/key pair), and repository credential hygiene.
- `tests/nginx/test_nginx_runtime.sh`: Acceptance test suite designed for controlled execution on the Debian VM, testing live TCP port isolation, TLS 1.2/1.3 handshakes (OpenSSL 3 compatible), TLS 1.0/1.1 rejection, certificate SAN matching, WordPress HTTPS routing, security headers, and HTTP 403 access control enforcement.
- `tests/nginx/README.md`: Documentation for executing static and runtime test suites.
- `tests/nginx/M4_REPORT.md`: This comprehensive milestone report.

---

## 2. NGINX and FastCGI Configuration

### Document Root and WordPress Routing
- Document Root: `/var/www/html`
- Directory Index: `index index.php index.html index.htm;`
- Front Controller:
  ```nginx
  location / {
      try_files $uri $uri/ /index.php?$args;
  }
  ```
  Requests for existing physical static assets are served directly; existing directories are inspected for index files; all other requests route to `/index.php?$args` for WordPress rewrite handling.

### FastCGI Forwarding Contract
- Upstream Destination: `wordpress:9000`
- Script Execution Boundary: `try_files $uri =404;` ensures that NGINX verifies physical existence of the requested `.php` script within `/var/www/html` before dispatching to PHP-FPM, preventing arbitrary script execution bugs.
- FastCGI Parameters:
  - `fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;`
  - `fastcgi_param PATH_INFO $fastcgi_path_info;`
  - `fastcgi_param HTTPS on;`
  - `fastcgi_param HTTP_SCHEME https;`
  - `fastcgi_param SERVER_PORT 443;`
  - `fastcgi_param SERVER_NAME $server_name;`
- Buffer Tuning & Timeouts:
  - `fastcgi_buffers 16 16k;`
  - `fastcgi_buffer_size 32k;`
  - `fastcgi_read_timeout 60s;`
  - `fastcgi_connect_timeout 60s;`
  - `fastcgi_send_timeout 60s;`

### Security Restrictions & Regex Ordering
In NGINX, regular expressions are evaluated sequentially based on their order in the configuration file. To prevent shadowing, security restrictions are placed immediately before `location ~ \.php$`:
1. Upload Execution Denial:
   ```nginx
   location ~* ^/wp-content/uploads/.*\.php$ {
       deny all;
       access_log off;
       log_not_found off;
   }
   ```
2. WordPress Configuration Protection:
   ```nginx
   location ~* /wp-config.*\.php$ {
       deny all;
       access_log off;
       log_not_found off;
   }
   ```
3. Dotfile Protection:
   ```nginx
   location ~ /\. {
       deny all;
       access_log off;
       log_not_found off;
   }
   ```
4. Sensitive File & Backup Denial:
   ```nginx
   location ~* \.(sql|bak|swp|backup|old|dist|log|ini|conf)$ {
       deny all;
       access_log off;
       log_not_found off;
   }
   ```

### Static Asset Caching & Header Preservation
Static assets (`.css`, `.js`, `.png`, `.jpg`, `.svg`, `.woff2`) are cached with `expires 30d;` and `Cache-Control "public, no-transform";`. Because NGINX child `add_header` directives disable inheritance of parent headers, `X-Frame-Options`, `X-Content-Type-Options: nosniff`, `X-XSS-Protection`, and `Referrer-Policy` are explicitly re-declared in this block.

---

## 3. TLS and Certificate Handling

### Protocol Restrictions
- Enforced Protocols: `ssl_protocols TLSv1.2 TLSv1.3;`
- Rejected Protocols: SSLv2, SSLv3, TLS 1.0, TLS 1.1 are strictly rejected.

### Cipher Suites
Modern ECDHE AEAD ciphers are configured, eliminating legacy DHE suites to prevent Logjam attacks:
```nginx
ssl_ciphers 'ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305';
ssl_prefer_server_ciphers off;
```

### Credential Paths & Secret Handling
- Certificate Path: `/run/secrets/tls_cert`
- Private Key Path: `/run/secrets/tls_key`
- Docker Compose Secrets: Mounted into the NGINX container without embedding in images.
- Verification in `entrypoint.sh`:
  - Validates file existence (`-f`) and non-empty status (`-s`).
  - Verifies X.509 format with `openssl x509 -in "$CERT_FILE" -noout`.
  - Verifies private key format with `openssl pkey -in "$KEY_FILE" -noout`.
  - Aborts with explicit exit code 1 if credentials are missing or corrupted.

### Development Certificate Generation Process
To generate a locally trusted or self-signed certificate on the Debian VM for `paalexan.42.fr` with required Subject Alternative Name (SAN):

```bash
mkdir -p secrets
openssl req -x509 -nodes -newkey rsa:3072 \
    -keyout secrets/tls.key \
    -out secrets/tls.crt \
    -days 365 \
    -subj "/CN=paalexan.42.fr" \
    -addext "subjectAltName=DNS:paalexan.42.fr"
chmod 600 secrets/tls.key
chmod 644 secrets/tls.crt
```

### Distinguishing Trust Errors from TLS Negotiation Failures
- **TLS Negotiation Failure:** Occurs during the TLS handshake before an encrypted channel is established (e.g. attempting to connect using TLS 1.0/1.1 or mismatched ciphers). Curl output displays `curl: (35) error:0A000102:SSL routines::unsupported protocol` or `alert handshake failure`. Adding `-k` or `--insecure` does not resolve this error because no session can be negotiated.
- **Certificate Trust Error:** The TLS handshake completes successfully (protocol and cipher negotiated), but the client trust store does not contain the root CA that signed the certificate. Curl output displays `curl: (60) SSL certificate problem: self-signed certificate`. Passing `-k` or `--cacert secrets/tls.crt` immediately allows the HTTPS request to succeed, demonstrating that TLS encryption is functioning properly.

---

## 4. Proposed Compose Integration Changes

The existing `srcs/docker-compose.yml` already contains the standard definition for NGINX:
```yaml
  nginx:
    image: nginx:inception
    build:
      context: ./requirements/nginx
      dockerfile: Dockerfile
    restart: unless-stopped
    ports:
      - "443:443"
    networks:
      - app_net
    volumes:
      - wordpress_data:/var/www/html:ro
    secrets:
      - tls_cert
      - tls_key
    depends_on:
      - wordpress
```

### Proposed Enhancements for Stack Integration
1. **Container Name Standardization:**
   Explicitly declare `container_name: nginx` for deterministic container identification.
2. **Healthcheck Configuration (OpenSSL 3 Compatible):**
   Add a container healthcheck testing local TLS availability with flexible spacing:
   ```yaml
   healthcheck:
     test: ["CMD-SHELL", "openssl s_client -connect 127.0.0.1:443 -servername paalexan.42.fr </dev/null 2>/dev/null | grep -qE 'Protocol[[:space:]]*:[[:space:]]*TLS'"]
     interval: 30s
     timeout: 5s
     retries: 3
     start_period: 10s
   ```
   *OpenSSL 3 Compatibility Note:* OpenSSL 3 formats protocol negotiation lines as `Protocol: TLSv1.3` (zero spaces before `:`), whereas OpenSSL 1.1 formatted them as `Protocol  : TLSv1.3` (two spaces). The regex `Protocol[[:space:]]*:[[:space:]]*TLS` reliably matches both versions.
3. **Secret Permissions Verification:**
   Ensure `secrets/tls.key` is created with mode `0600` on the Debian host so that Compose mounts it with restricted permissions.

---

## 5. Exact Validation Performed

1. **Static Invariant Test Suite (`tests/nginx/test_nginx_static.sh`):**
   - 28 out of 28 automated checks passed under `LC_ALL=C` and `LC_ALL=C.UTF-8`.
   - Verified custom image construction from `debian:bookworm-slim`.
   - Verified APT cache cleanup and default Debian site removal.
   - Verified port 443 exclusivity (absence of port 80).
   - Verified foreground process model (`daemon off;`) and `exec "$@"` handover.
   - Verified absence of artificial keep-alive loops (`tail -f`, `sleep infinity`).
   - Verified secret isolation and `.dockerignore` patterns (`*.key`, `*.crt`, `*.pem`, `*.env`).
   - Verified entrypoint error handling for missing certificate, empty certificate, missing key, empty key, corrupt certificate format, corrupt key format, and mismatched certificate/key pair.
   - Verified encoding invariants: locale-independent raw byte scanner detected zero em dash bytes, correctly ignored literal `\u2014` sequence fixture, and correctly flagged actual UTF-8 em dash fixture.
2. **Abstract Syntax & Semantic Parser (`tests/nginx/verify_nginx_config.py`):**
   - Tokenized and parsed configuration AST for `nginx.conf` and `default.conf`.
   - Verified `user www-data;`, `server_tokens off;`, `client_max_body_size 64M;`.
   - Verified TLS protocol restriction to TLS 1.2 and TLS 1.3 only.
   - Verified secret paths `/run/secrets/tls_cert` and `/run/secrets/tls_key`.
   - Verified WordPress front-controller and FastCGI parameter contracts.
   - Verified sequential regex location ordering (upload and `wp-config` denials strictly precede generic PHP).
   - Verified security headers preservation in static asset location.
3. **Repository Foundation Invariant Suite (`tests/test_invariants.sh`):**
   - 16 out of 16 tests passed.
   - Verified Docker mock isolation, volume preservation, host boundary guards, and sync filtering.
4. **Script Syntax & Style Diagnostics:**
   - `bash -n` verified clean syntax across all shell scripts.
   - `shellcheck` verified zero errors, warnings, or style notices across all scripts.
   - `git diff --check` confirmed clean patches without trailing whitespace or formatting defects.

---

## 6. Audit 1 Findings

During Pass 2, an independent reviewer subagent conducted an adversarial code review of all implemented files, identifying:

1. **Finding 1 (Critical): NGINX Regex Location Ordering Shadows Uploads Execution Denial**
   - In `conf/default.conf`, `location ~ \.php$` was declared before `location ~* ^/wp-content/uploads/.*\.php$`.
   - In NGINX, regular expressions evaluate sequentially; any PHP file in uploads matched the generic PHP block first, exposing the service to Remote Code Execution (RCE) via uploaded PHP files.
2. **Finding 2 (Major): `wp-config.php` Access Denial Ordering**
   - `location ~* /wp-config.*\.php$` was declared after `location ~ \.php$`, allowing requests to `/wp-config.php` to reach PHP-FPM rather than being blocked with HTTP 403.
3. **Finding 3 (Major): Inadequate Location Ordering Checks in Static Validator**
   - `verify_nginx_config.py` verified the presence of location blocks but did not assert their sequence in `server.children`, allowing the shadowing flaw to pass unnoticed.
4. **Finding 4 (Minor): Header Inheritance Dropping on Static Assets**
   - Defining `add_header Cache-Control` inside `location ~* \.(css|js|...)$` disabled inheritance of server-level security headers (`X-Content-Type-Options`, `X-Frame-Options`).
5. **Finding 5 (Minor): Missing Private Key Format Validation in Entrypoint**
   - `entrypoint.sh` validated certificate format with `openssl x509`, but did not check private key format with `openssl pkey`.
6. **Findings 6 to 8 (Observations):**
   - Cipher suite included legacy DHE suites without explicit `ssl_dhparam`.
   - Custom error page `location = /50x.html` referenced `/var/www/html` instead of Debian's package error directory `/usr/share/nginx/html`.

---

## 7. Corrections Applied

During Pass 3, the following remediation steps were implemented:

1. **Reordered Location Directives in `conf/default.conf`:**
   Moved all security restriction blocks (`uploads/*.php`, `wp-config`, dotfiles, backups) immediately before `location ~ \.php$`.
2. **Re-declared Security Headers in Static Asset Block:**
   Added `X-Frame-Options`, `X-Content-Type-Options: nosniff`, `X-XSS-Protection`, and `Referrer-Policy` to `location ~* \.(css|js|...)$`.
3. **Enhanced AST Validator (`verify_nginx_config.py`):**
   Added strict index ordering checks asserting `upload_idx < php_idx`, `wp_cfg_idx < php_idx`, and `dot_idx < php_idx`. Added assertion verifying security headers inside the static location.
4. **Enhanced Entrypoint Secret Validation (`entrypoint.sh`):**
   Added `openssl pkey -in "${KEY_FILE}" -noout 2>/dev/null` check in Step 3.
5. **Modernized Ciphers & Error Pages:**
   Restricted ciphers to modern ECDHE AEAD suites. Pointed `/50x.html` root to `/usr/share/nginx/html`.
6. **Added Regression Test Coverage (`test_nginx_static.sh`):**
   Added test cases for empty private keys, corrupt certificate formats, and corrupt private key formats.

---

## 8. Audit 2 Findings

During Pass 4, a fresh independent senior security reviewer subagent conducted a second independent audit:

- **Verification of Audit 1 Finding 1 (Uploads Regex Order):** Resolved. Verified at `conf/default.conf` line 60.
- **Verification of Audit 1 Finding 2 (`wp-config.php` Order):** Resolved. Verified at line 66.
- **Verification of Audit 1 Finding 3 (Validator Sequence Check):** Resolved. Verified at `verify_nginx_config.py` lines 344-364.
- **Verification of Audit 1 Finding 4 (Static Headers):** Resolved. Verified at lines 123-133.
- **Verification of Audit 1 Finding 5 (Private Key Validation):** Resolved. Verified at `entrypoint.sh` lines 54-63.
- **Verification of Audit 1 Observations 6 to 8:** Resolved. Modern ECDHE AEAD ciphers active; `/50x.html` routed to `/usr/share/nginx/html`.
- **New Findings or Regressions:** None identified.
- **Audit 2 Final Verdict:** **PASS (Approved for Milestone M4)**.

---

## 9. Supervisor Review Follow-up & Defect Remediation

Following the independent supervisor audit, a confirmed P2 test defect was reported:

### Defect Analysis
- **Defect:** `test_nginx_static.sh:58` used `grep -rn $'\u2014'`. Under `LC_ALL=C`, Bash expands `$'\u2014'` to the 6 literal ASCII characters `\u2014`. Grep then searched for the literal string `\u2014`, matching occurrences in comments and regex assertions, causing false test failure under `LC_ALL=C`.

### Actions Taken
1. **Locale-Independent UTF-8 Scanner:** Replaced the grep check with a Python-based binary scanner inspecting raw bytes `0xE2 0x80 0x94`. Works identically under `LC_ALL=C` and UTF-8 locales.
2. **Regression Test Added:** Added automated test fixtures in `test_nginx_static.sh` verifying that literal `\u2014` sequences are ignored while actual UTF-8 em dashes are detected.
3. **Negative Entrypoint Mismatch Test:** Added an offline, non-destructive test using a sandboxed mock NGINX binary and two distinct certificate/key pairs. Verified that `entrypoint.sh` fails with code 1 and outputs `key values mismatch` when certificate and private key do not match.
4. **OpenSSL 3 Compatibility:** Updated `test_nginx_runtime.sh` and the proposed Compose healthcheck with regex `Protocol[[:space:]]*:[[:space:]]*TLS` to support both OpenSSL 1.1 (`Protocol  :`) and OpenSSL 3 (`Protocol:`).

---

## 10. Remaining Risks and Debian-only Tests

### Operational Risks & Considerations
1. **File Existence Validation Across Containers:**
   The `try_files $uri =404;` directive validates file existence inside the NGINX container before proxying to PHP-FPM. This relies on the Compose named volume `wordpress_data` being mounted identically at `/var/www/html` in both containers. The `:ro` mount flag in NGINX prevents any modification of WordPress files by the web server process.
2. **Self-Signed Certificate Trust Warnings:**
   During evaluation, browsers and HTTP clients will display warnings for self-signed certificates unless the certificate is added to the system CA store. For CLI validation, pass `-k` or `--cacert secrets/tls.crt`.

### Debian-only Runtime Tests
To execute acceptance testing on the Debian Inception VM once containers are started:

```bash
# 1. Start stack inside Debian VM
make up

# 2. Run automated runtime acceptance suite
./tests/nginx/test_nginx_runtime.sh 127.0.0.1 paalexan.42.fr

# 3. Verify TLS 1.2 handshake
openssl s_client -connect paalexan.42.fr:443 -servername paalexan.42.fr -tls1_2 </dev/null

# 4. Verify TLS 1.3 handshake
openssl s_client -connect paalexan.42.fr:443 -servername paalexan.42.fr -tls1_3 </dev/null

# 5. Verify TLS 1.0 rejection
openssl s_client -connect paalexan.42.fr:443 -servername paalexan.42.fr -tls1 </dev/null

# 6. Verify TLS 1.1 rejection
openssl s_client -connect paalexan.42.fr:443 -servername paalexan.42.fr -tls1_1 </dev/null

# 7. Verify port 80 is not listening
nc -z -v 127.0.0.1 80 || echo "Port 80 closed as required"
```

---

## 11. Git Status and Diff Summary

### Git Status
```text
On branch feat/inception-nginx
Changes not staged for commit:
	modified:   srcs/requirements/nginx/.dockerignore
	modified:   srcs/requirements/nginx/Dockerfile

Untracked files:
	srcs/requirements/nginx/conf/
	srcs/requirements/nginx/tools/
	tests/nginx/
```

### Git Diff Summary
- Exclusively modified and created files within `srcs/requirements/nginx/` and `tests/nginx/`.
- No shared Compose, Makefile, `.env.example`, MariaDB, or WordPress files were modified.
- No Git commits, pushes, merges, or PR creations were performed.
- All files remain available in the working tree for supervisor review and commit.
