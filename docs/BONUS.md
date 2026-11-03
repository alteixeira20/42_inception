
# Bonus Services

> [!IMPORTANT]
> **Status: Design and implementation reference**
>
> Inception v5.4 contains five optional objectives. They are evaluated only when the entire mandatory infrastructure is correctly implemented and functioning.
>
> Complete and validate NGINX, WordPress, and MariaDB before enabling bonus services.

## Overview

The bonus infrastructure extends the mandatory WordPress stack without introducing mandatory dependencies.

| Bonus | Technology | Purpose |
|---|---|---|
| 1. Object cache | Redis | Improve WordPress caching |
| 2. File transfer | vsftpd + FTPS | Secure access to WordPress files |
| 3. Static website | HTML, CSS, JavaScript + Lighttpd | Independent developer portfolio |
| 4. Database administration | Adminer + PHP-FPM | Manage MariaDB through a web interface |
| 5. Custom service | Monit | Monitor infrastructure availability |

Each bonus service must:

- Use a dedicated container and custom Dockerfile.
- Be built from Debian 12.
- Use an explicitly tagged image, without `latest`.
- Have a genuine foreground service process.
- Respect Docker network and storage boundaries.
- Avoid exposing unnecessary ports.
- Be independently verifiable.

### Implementation order

```text
Mandatory Infrastructure
        |
        v
    Redis Cache
        |
        v
     FTP / FTPS
        |
        v
 Static Portfolio
        |
        v
      Adminer
        |
        v
       Monit
        |
        v
Full Integration Tests
```

The bonus services may be developed individually, but the completed stack must support running them together.

## Bonus 1: Redis object caching

### Objective

Implement Redis as a persistent WordPress object-cache backend.

WordPress normally performs repeated database queries and object calculations. Redis can retain reusable objects in memory and reduce unnecessary database work.

> [!NOTE]
> A *persistent object cache* retains cached objects between WordPress requests. This does not mean Redis itself must persist cached entries to disk.
>
> The cache is reconstructable, so the selected design does not require an additional Redis volume.

### Architecture

```text
WordPress / PHP-FPM
        |
        | WordPress Object Cache API
        v
Redis Object Cache Plugin
        |
        | TCP 6379
        v
Redis Container
```

Redis connects only to `data_net`. It does not publish port 6379 to the VM host.

### Implementation requirements

1. Build a custom Redis image using Debian 12.
2. Install the required Redis server package.
3. Configure Redis to run in the foreground.
4. Apply suitable authentication and memory limits.
5. Configure Redis persistence according to the disposable-cache design.
6. Install the PHP Redis extension in the WordPress image.
7. Install a compatible WordPress object-cache plugin.
8. Configure the plugin to connect using Docker service discovery.
9. Enable caching after verifying Redis connectivity.

The WordPress container must not unconditionally depend on Redis.

### Important integration detail

The Redis Object Cache plugin uses a WordPress drop-in file, typically `wp-content/object-cache.php`.

Because WordPress files reside in a named volume, this file can survive container recreation.

Simply stopping Redis may leave WordPress configured to use an unavailable cache backend.

Implement an explicit cache-disable or fallback procedure.

<details>
<summary><strong>Suggested WP-CLI operations</strong></summary>

The Redis Object Cache plugin supports WP-CLI integration.

Relevant operations include:

```bash
wp redis status
wp redis enable
wp redis disable
```

Execute these commands in the WordPress container with the appropriate WordPress path and execution user.

Verify plugin installation and command availability before using them.

**Reference:** [Redis Object Cache](https://wordpress.org/plugins/redis-cache/)

</details>

### Validation

- [ ] Redis starts and remains running.
- [ ] WordPress successfully connects to Redis.
- [ ] Persistent object caching is enabled.
- [ ] Cache activity can be demonstrated.
- [ ] Redis has no published host port.
- [ ] Disabling the Redis integration preserves WordPress functionality.
- [ ] The mandatory stack works without the Redis container.

**References:**
- [Redis documentation](https://redis.io/docs/latest/)
- [WordPress Object Cache API](https://developer.wordpress.org/reference/classes/wp_object_cache/)
- [Redis Object Cache plugin](https://wordpress.org/plugins/redis-cache/)

---

## Bonus 2: Secure FTP server

### Objective

Provide file transfer access to the WordPress website volume through a dedicated FTP container.

The selected implementation uses `vsftpd` with explicit FTPS for encrypted transfers.

### Architecture

```text
FTPS Client
    |
    | Control connection: TCP 21
    | Data connections: Passive port range
    v
vsftpd Container
    |
    | Restricted filesystem access
    v
WordPress Named Volume
```

The FTP service shares the existing `wordpress_data` volume. It does not require a separate website-data volume.

### Implementation requirements

1. Build a dedicated Debian 12 image.
2. Install `vsftpd` and its required dependencies.
3. Create a dedicated FTP account.
4. Restrict the account to an approved WordPress directory.
5. Configure explicit TLS for control and data connections.
6. Configure passive FTP mode.
7. Select a narrow passive port range.
8. Configure an externally reachable passive address.
9. Mount the WordPress named volume with appropriate permissions.
10. Run `vsftpd` as the container's main process.

The exact writable directory must be selected to avoid granting unnecessary access to WordPress configuration or executable files.

> [!CAUTION]
> Allowing FTP uploads into directories containing executable PHP files can introduce security risks.
>
> Restrict write access where practical, and do not grant the FTP account unrestricted control over the WordPress installation.

### Passive mode and VM networking

FTP uses separate control and data connections.

A passive FTP transfer requires the client to connect to an additional port advertised by the server.

A possible range is:

```text
21100-21110/TCP
```

The exact range is a configuration decision, not a subject requirement.

If VirtualBox uses NAT, the port range may require forwarding at both the VM and Docker networking layers.

The server must advertise an address reachable by the FTP client, not an internal Docker-only address.

<details>
<summary><strong>FTP, FTPS, and SFTP differences</strong></summary>

| Protocol | Security | Transport |
|---|---|---|
| FTP | Unencrypted by default | FTP control and data connections |
| Explicit FTPS | FTP upgraded with TLS | FTP control and data connections |
| SFTP | Encrypted through SSH | SSH connection |

FTPS is the selected implementation because the subject explicitly requests an FTP server.

SFTP is a different protocol and should not be substituted without confirming evaluation acceptance.

**Reference:** [RFC 4217: Securing FTP with TLS](https://www.rfc-editor.org/rfc/rfc4217)

</details>

### Validation

- [ ] The FTP server runs in its own container.
- [ ] Explicit FTPS authentication succeeds.
- [ ] Unencrypted authentication is rejected.
- [ ] Upload and download operations work.
- [ ] Passive-mode data transfers succeed.
- [ ] Uploaded files appear in the intended WordPress directory.
- [ ] Access outside the permitted directory is denied.
- [ ] Database files are not accessible through FTP.
- [ ] Disabling FTP does not affect WordPress.

**References:**
- [vsftpd project](https://security.appspot.com/vsftpd.html)
- [FTP protocol, RFC 959](https://www.rfc-editor.org/rfc/rfc959)
- [FTP over TLS, RFC 4217](https://www.rfc-editor.org/rfc/rfc4217)

---

## Bonus 3: Static developer portfolio

### Objective

Build a simple static website using a language other than PHP.

The selected implementation is an independent developer portfolio written in HTML, CSS, and JavaScript, served by Lighttpd.

### Separation from WordPress

The two websites have distinct responsibilities:

| WordPress | Static portfolio |
|---|---|
| Mandatory | Bonus |
| Inception infrastructure presentation | Developer and project showcase |
| PHP-FPM | Lighttpd |
| Uses MariaDB | No database |
| Dynamic content | Static content |

The static website must run in a dedicated container. It is not a WordPress page or theme.

### Architecture

```text
Browser
   |
   | HTTPS
   v
NGINX
   |
   | /showcase/
   v
Lighttpd Container
   |
   v
HTML / CSS / JavaScript
```

NGINX handles public HTTPS. Lighttpd serves the static files internally over HTTP.

### Proposed content

The portfolio should remain lightweight and can contain:

- Introduction and engineering focus.
- Selected software projects.
- Technical skills and tools.
- Relevant GitHub and professional links.
- Responsive navigation and layout.

The content can evolve without changing the infrastructure architecture.

### Implementation requirements

1. Create a dedicated Debian 12 Dockerfile.
2. Install Lighttpd.
3. Create the static website files.
4. Copy them into the image.
5. Configure the document root and listening port.
6. Run Lighttpd in the foreground.
7. Connect the service to `app_net`.
8. Configure NGINX routing under `/showcase/`.
9. Verify static resource paths and navigation.

No PHP runtime, database, or persistent volume is required.

### Reverse-proxy considerations

A website served under `/showcase/` must handle its URL prefix correctly.

For example, root-relative references such as `/style.css` may point to the main WordPress website rather than the portfolio.

Use compatible asset paths or an appropriate NGINX path-rewriting strategy.

The portfolio's absence must not prevent NGINX from starting.

<details>
<summary><strong>Suggested source structure</strong></summary>

```text
srcs/requirements/bonus/portfolio/
├── Dockerfile
├── .dockerignore
├── conf/
│   └── lighttpd.conf
└── site/
    ├── index.html
    ├── css/
    │   └── style.css
    ├── js/
    │   └── main.js
    └── assets/
```

This structure separates the web server configuration from the static application files.

**Reference:** [Lighttpd documentation](https://redmine.lighttpd.net/projects/lighttpd/wiki)

</details>

### Validation

- [ ] The portfolio has its own Dockerfile and container.
- [ ] The site uses no PHP.
- [ ] HTML, CSS, JavaScript, and images load correctly.
- [ ] The layout works on desktop and mobile viewports.
- [ ] The site is accessible through `/showcase/`.
- [ ] No additional HTTP port is published.
- [ ] The service does not depend on MariaDB.
- [ ] Disabling the portfolio does not affect WordPress.

**References:**
- [MDN: HTML](https://developer.mozilla.org/en-US/docs/Web/HTML)
- [MDN: CSS](https://developer.mozilla.org/en-US/docs/Web/CSS)
- [MDN: JavaScript](https://developer.mozilla.org/en-US/docs/Web/JavaScript)
- [Lighttpd](https://www.lighttpd.net/)

---

## Bonus 4: Adminer

### Objective

Provide a browser-based interface for inspecting and managing the MariaDB database.

Adminer is a PHP-based database administration application distributed as a compact PHP application.

### Architecture

```text
Browser
   |
   | HTTPS /adminer/
   v
NGINX
   |
   | Additional authentication
   |
   | FastCGI
   v
Adminer + PHP-FPM
   |
   | SQL
   v
MariaDB
```

Adminer is deployed in its own container and uses the existing NGINX entry point.

### Implementation requirements

1. Build a dedicated Debian 12 image.
2. Install PHP-FPM and required database extensions.
3. Obtain a specific, verified Adminer release.
4. Keep the Adminer application in the Adminer container.
5. Configure PHP-FPM to run in the foreground.
6. Connect Adminer to `app_net` and `data_net`.
7. Configure NGINX to forward `/adminer/` requests through FastCGI.
8. Add an independent authentication layer.
9. Assign Adminer to its own Compose profile.

Adminer does not require an additional database or persistent volume.

### FastCGI path handling

NGINX and Adminer use separate container filesystems.

The FastCGI `SCRIPT_FILENAME` parameter must identify the real Adminer script path inside the PHP-FPM container.

The NGINX configuration must handle the `/adminer/` prefix correctly instead of assuming the script exists in NGINX's local WordPress document root.

### Access controls

Adminer is disabled by default.

When enabled:

- Access requires NGINX-level authentication.
- Database authentication is still required.
- Database privileges are enforced by MariaDB.
- No MariaDB port is published to the VM host.

> [!WARNING]
> Adminer is a database administration tool with potentially destructive capabilities.
>
> Protect the interface, avoid routine root database access, and disable the service when it is not needed.

<details>
<summary><strong>Why two authentication layers?</strong></summary>

**NGINX authentication** controls who can reach the Adminer application.

**MariaDB authentication** controls which database operations the authenticated user may perform.

These are independent security boundaries.

A user who passes NGINX authentication still needs valid database credentials.

**References:**
- [NGINX HTTP Basic Authentication](https://docs.nginx.com/nginx/admin-guide/security-controls/configuring-http-basic-authentication/)
- [MariaDB account management](https://mariadb.com/docs/server/reference/sql-statements/account-management-sql-statements/)

</details>

### Validation

- [ ] Adminer starts through its dedicated profile.
- [ ] The interface is accessible over HTTPS.
- [ ] NGINX authentication is required.
- [ ] Valid database credentials permit authorized operations.
- [ ] Invalid database credentials are rejected.
- [ ] Restricted accounts cannot exceed their privileges.
- [ ] No additional host port is required.
- [ ] Disabling Adminer does not break NGINX or WordPress.

**Reference:** [Adminer official documentation](https://www.adminer.org/en/)

---

## Bonus 5: Infrastructure monitoring

### Objective

Implement a useful custom service that monitors infrastructure availability.

The selected tool is Monit, a lightweight Unix monitoring utility.

This service demonstrates operational monitoring, health detection, and failure reporting.

### Architecture

```text
              Monit Container
                    |
         +----------+----------+
         |          |          |
       HTTPS       TCP        HTTP
         |          |          |
       NGINX      MariaDB    Portfolio
         |
       WordPress

Additional checks:
- Redis
- FTP
- Adminer when enabled
```

Monit uses network checks and does not require access to the Docker daemon.

### Implementation requirements

1. Build a custom Debian 12 image.
2. Install Monit.
3. Create a dedicated monitoring configuration.
4. Define checks for the available infrastructure services.
5. Configure a suitable monitoring interval.
6. Send monitoring output to container logs.
7. Execute Monit in the foreground.
8. Connect Monit to the required Docker networks.
9. Handle disabled optional services correctly.

Monit must not mount `/var/run/docker.sock` or operate as a privileged container.

### Monitoring checks

| Service | Proposed check | Expected result |
|---|---|---|
| NGINX | HTTPS request | Valid application response |
| WordPress | HTTPS application request | Website available |
| MariaDB | TCP connection | Database listener reachable |
| Redis | TCP or Redis protocol check | Cache available |
| FTP | Control-port check | FTP server reachable |
| Portfolio | HTTP request | Static page available |
| Adminer | HTTP/FastCGI-backed availability | Available when enabled |

A TCP check proves reachability, not necessarily complete application health.

Use application-level checks where they provide meaningful additional evidence.

### Running Monit correctly

Monit supports foreground execution through its `-I` option.

Its configuration should define the monitoring interval and checks.

Do not use an infinite shell loop to keep the monitoring container alive.

### Disabled services

Monit must distinguish between:

- A service that should be running but has failed.
- A bonus service intentionally disabled through its Compose profile.

Use monitoring configurations or activation rules that correspond to the active service set.

Do not report intentionally disabled services as unexpected failures.

<details>
<summary><strong>Monitoring vs recovery</strong></summary>

| Mechanism | Responsibility |
|---|---|
| Docker restart policy | Restart eligible terminated containers |
| Docker health check | Report container health |
| Monit | Observe services and report abnormal conditions |
| Manual intervention | Investigate and resolve failures outside automatic recovery |

Monit performs passive checks in this architecture.

It must not directly restart unrelated containers or require Docker administrative privileges.

**Reference:** [Monit manual](https://mmonit.com/monit/documentation/monit.html)

</details>

### Validation

- [ ] Monit runs in its dedicated container.
- [ ] Monitoring checks report healthy services.
- [ ] Stopping a monitored service produces a failure indication.
- [ ] Restoring the service produces a recovery indication.
- [ ] Optional services are handled according to their activation status.
- [ ] Monitoring does not require a Docker socket.
- [ ] Monitoring does not restart other containers directly.
- [ ] The monitoring process runs in the foreground.

**Reference:** [Monit documentation](https://mmonit.com/monit/documentation/monit.html)

---

## Bonus orchestration

### Compose profiles

The proposed profiles are:

| Profile | Services |
|---|---|
| Default | NGINX, WordPress, MariaDB |
| `bonus` | Redis, FTP, portfolio, Monit |
| `adminer` | Adminer |

Unprofiled services remain available in every configuration.

<details>
<summary><strong>Example profile activation</strong></summary>

With the Compose file and environment configured, profile activation follows this pattern:

```bash
docker compose \
    --env-file srcs/.env \
    -f srcs/docker-compose.yml \
    --profile bonus \
    up -d --build
```

To activate every bonus service:

```bash
docker compose \
    --env-file srcs/.env \
    -f srcs/docker-compose.yml \
    --profile bonus \
    --profile adminer \
    up -d --build
```

These are reference commands. The root Makefile will provide the normal project interface.

**Reference:** [Docker Compose profiles](https://docs.docker.com/compose/how-tos/profiles/)

</details>

### Makefile interface

| Command | Intended behavior |
|---|---|
| `make up` | Start mandatory services |
| `make bonus` | Start general bonus services |
| `make adminer` | Activate Adminer |
| `make all` | Start all services |
| `make status` | Inspect running services |
| `make logs` | View container logs |
| `make down` | Stop the infrastructure without removing persistent data |

The targets are part of the intended interface and must be implemented and verified.

### Preventing bonus dependencies

Two important conditions apply.

**1. NGINX startup must remain independent.**

A statically resolved upstream referring to a missing optional container may prevent NGINX from starting.

Use a routing strategy that supports unavailable optional services, such as appropriately configured runtime DNS resolution.

**2. WordPress startup must remain independent.**

Redis must not be an unconditional WordPress dependency. Its cache integration must support a clean transition between mandatory-only and bonus operation.

> [!IMPORTANT]
> Enabling a bonus service must not invalidate the mandatory infrastructure.
>
> Disabling a bonus service must not prevent mandatory services from starting.

## Security considerations

The bonus infrastructure introduces additional network and application exposure.

| Component | Security requirement |
|---|---|
| Redis | Private network access, no published port |
| FTPS | Encrypted credentials, restricted user and filesystem access |
| Portfolio | No PHP execution or unnecessary writable storage |
| Adminer | On-demand activation, independent authentication |
| Monit | Passive monitoring, no Docker socket |
| NGINX | Secure routing, TLS, controlled optional upstreams |

Secrets must remain outside Git. Every service receives only the configuration and credentials necessary for its responsibilities.

> [!CAUTION]
> These choices are intended for an educational, locally hosted infrastructure. Additional protections would be necessary before exposing administrative interfaces to an untrusted public network.

## Final bonus validation

The bonus implementation is complete only when all five objectives are demonstrated.

### Individual services

- [ ] Redis provides WordPress object caching.
- [ ] FTPS provides encrypted file transfers to WordPress storage.
- [ ] The independent static portfolio is served correctly.
- [ ] Adminer permits authenticated database administration.
- [ ] Monit observes service availability.

### Integration

- [ ] All five bonus services build from custom Debian 12 Dockerfiles.
- [ ] Every service runs in a dedicated container.
- [ ] No ready-made application images are used.
- [ ] No prohibited container keep-alive loops are used.
- [ ] Only explicitly required host ports are published.
- [ ] All services can operate together.
- [ ] The mandatory stack remains functional without bonus services.
- [ ] Disabling individual bonuses does not corrupt persistent data.
- [ ] Bonus access and authorization boundaries behave as intended.

### Failure scenarios

Test at least:

1. Redis unavailable while WordPress continues functioning.
2. FTPS disabled while WordPress retains its files.
3. Portfolio container stopped without disrupting NGINX.
4. Adminer disabled while MariaDB remains available to WordPress.
5. Monit detecting a failed service and later reporting recovery.
6. Full stack shutdown and restart without losing WordPress data.

Document observed results and unresolved issues in [VALIDATION.md](VALIDATION.md).

## References

- [Inception architecture](ARCHITECTURE.md)
- [Core concepts](CONCEPTS.md)
- [Implementation guide](BUILD_GUIDE.md)
- [Validation procedures](VALIDATION.md)
- [Docker Compose profiles](https://docs.docker.com/compose/how-tos/profiles/)
- [Redis Object Cache](https://wordpress.org/plugins/redis-cache/)
- [vsftpd](https://security.appspot.com/vsftpd.html)
- [Lighttpd](https://www.lighttpd.net/)
- [Adminer](https://www.adminer.org/en/)
- [Monit](https://mmonit.com/monit/documentation/monit.html)
