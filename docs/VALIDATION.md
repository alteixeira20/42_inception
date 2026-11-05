# Validation

> [!IMPORTANT]
> **Status: Validation specification**
>
> This document defines how to verify Inception against subject v5.4, including functional requirements, security boundaries, persistent storage, bonus services, and recovery.
>
> The checklists are acceptance criteria, not evidence that the infrastructure has already passed. Record actual results after implementation.
>
> **The mandatory infrastructure must pass every applicable requirement before bonus services are considered complete.**

## Overview

Validation follows five stages:

```text
Source and Configuration
          |
          v
Mandatory Infrastructure
          |
          v
Persistence and Security
          |
          v
Bonus Services
          |
          v
Clean Rebuild and Defense
```

| Stage | Objective |
|---|---|
| 1. Static inspection | Verify repository structure, configuration, and Dockerfiles |
| 2. Mandatory validation | Verify NGINX, WordPress, MariaDB, and their integration |
| 3. Persistence and security | Verify storage, network isolation, credentials, and recovery |
| 4. Bonus validation | Verify each optional service independently and together |
| 5. Final acceptance | Rebuild from source and demonstrate the complete infrastructure |

### Validation practices

- Perform normal checks without deleting existing data.
- Use temporary test content where possible.
- Record the commands, results, and failures.
- Investigate discrepancies before marking a requirement as passed.
- Never treat a running container as sufficient proof of application correctness.
- Repeat relevant checks after significant implementation changes.

### Subject-focused acceptance priorities

These checks follow the Inception v5.4 subject. They are **planned acceptance tests**, not statements that the infrastructure has already passed.

| Requirement | Observable acceptance check |
|---|---|
| Repository structure | Root `Makefile`, `README.md`, `USER_DOC.md`, `DEV_DOC.md`; all application configuration in `srcs/` |
| Make and Compose | A plain `make` builds and starts the mandatory application through Docker Compose |
| Custom images | One Dockerfile per service; image repository names match service names; permitted Debian/Alpine base; no `latest` or prebuilt application images |
| Process model | Main service stays in foreground; no artificial shell loops, background daemons, or fake keep-alive commands |
| Network restrictions | Explicit Docker networks; no host networking or legacy links; only NGINX publishes the mandatory website port 443 |
| Secrets | Mandatory `.env`, environment variables, and no committed passwords or keys |
| TLS | Only TLS 1.2 and 1.3 accepted; HTTP port 80 unavailable |
| WordPress | Fully initialized, two accounts, administrator name without `admin`, browser edit and non-admin comment work |
| MariaDB | Nonempty database, functional credentials, no published database port |
| Volumes | Two Docker named volumes; actual mountpoints are under `/home/paalexan/data/` |
| Repeatability | Fresh startup without preexisting images/volumes succeeds; a separate persistence test survives reboot |
| Optional services | All five built independently; mandatory stack works when bonuses are disabled |

During development, mark each result only after running the check on the current code revision.

## 1. Prepare the validation environment

Run the checks inside the Debian 12 VM unless a step explicitly requires a browser or client outside the VM.

### Prerequisites

- Debian 12 is installed.
- Docker Engine and Docker Compose are available.
- The repository contains the completed implementation.
- Local environment variables and secret files are configured.
- The required website domain resolves to the VM.
- The root Makefile is available.

### Verify the host

```bash
cat /etc/os-release
uname -m
dpkg-query -W git make curl ca-certificates openssl rsync
locale
docker --version
docker compose version
docker buildx version
docker info --format '{{.DockerRootDir}}'
```

Expected results:

- Debian 12 (Bookworm).
- Supported CPU architecture (`x86_64`).
- Essential administration and build utilities installed and verified (`git`, `make`, `curl`, `ca-certificates`, `openssl`, `rsync 3.2.7`).
- System locales generated and verified (`en_US.UTF-8`, `pt_PT.UTF-8`).
- Docker Engine 29.9.3 active and enabled; Docker Compose 5.7.0 and Buildx 0.38.1 installed.
- Docker data directory under `/home/paalexan/data`.

### Shared commands

From the repository root, define the following shell helper for this validation session:

```bash
dc() {
    docker compose \
        --env-file srcs/.env \
        -f srcs/docker-compose.yml \
        "$@"
}
```

Examples:

```bash
dc config --quiet
dc ps
dc logs --tail=50
```

If Docker requires administrator privileges, use the equivalent authorized invocation.

> [!NOTE]
> The `dc` helper is only a convenience for this document. The project Makefile remains the primary interface.
>
> Commands such as `dc exec` assume the relevant service has already started.

## 2. Static repository inspection

Verify the submitted project structure before building containers.

### Required files

| Path | Requirement |
|---|---|
| `Makefile` | Root-level infrastructure build and management |
| `srcs/docker-compose.yml` | Docker Compose configuration |
| `srcs/requirements/` | Service Dockerfiles and configuration |
| `README.md` | Project description and required comparisons |
| `USER_DOC.md` | User and administrator instructions |
| `DEV_DOC.md` | Developer setup and operations |

Additional documentation is maintained under `docs/`.

### Commands

```bash
git status --short
git ls-files
find srcs/requirements -name Dockerfile -type f
```

Expected results:

- Required files exist in the repository.
- Each service has its own Dockerfile.
- No local credentials or secret files are tracked.
- Uncommitted changes are identified before the final submission.

### Verify Dockerfiles

Every Dockerfile must:

- Use the permitted Debian 12 base image.
- Install and configure its own service.
- Avoid prebuilt application images.
- Avoid the `latest` tag.
- Avoid embedding credentials.
- Execute a genuine application process.

Inspect the base-image declarations:

```bash
grep -R -n '^FROM ' srcs/requirements \
    --include='Dockerfile'
```

Expected result: Every service uses an explicitly selected permitted Debian 12 base image.

> [!WARNING]
> A Dockerfile inspection alone does not prove the resulting image was built correctly.
>
> Verify the built images and their runtime behavior separately.

### Validate Compose

Mandatory configuration:

```bash
dc config --quiet
dc config --services
```

Full configuration:

```bash
dc --profile bonus --profile adminer config --quiet
dc --profile bonus --profile adminer config --services
```

Expected results:

- Both configurations validate.
- The default service list contains NGINX, WordPress, and MariaDB.
- The full configuration contains all eight services.
- No mandatory service requires an inactive bonus dependency.

### Image naming

The subject requires each Docker image to have the same name as its corresponding service.

Verify the configured image repository names:

| Service | Expected image name |
|---|---|
| `nginx` | `nginx` |
| `wordpress` | `wordpress` |
| `mariadb` | `mariadb` |
| `redis` | `redis` |
| `ftp` | `ftp` |
| `portfolio` | `portfolio` |
| `adminer` | `adminer` |
| `monit` | `monit` |

Explicit non-`latest` tags may be appended, such as `nginx:inception`.

> [!NOTE]
> Compose project prefixes can change container and volume names. The configured image repository names must still match their corresponding services.

### Acceptance criteria

- [ ] Repository structure satisfies the subject.
- [ ] All required documentation files exist.
- [ ] Eight custom Dockerfiles are present.
- [ ] Base images satisfy the subject.
- [ ] No prebuilt application images are used.
- [ ] No `latest` tags are used.
- [ ] Image repository names match service names.
- [ ] Mandatory and full Compose configurations validate.
- [ ] Local credentials are excluded from Git.

## 3. Mandatory infrastructure

### Build and start

Start the mandatory infrastructure using the Makefile:

```bash
make up
```

Inspect the running services:

```bash
dc ps
docker ps
```

Expected result: NGINX, WordPress, and MariaDB are running.

Inspect their logs:

```bash
dc logs --tail=100 nginx
dc logs --tail=100 wordpress
dc logs --tail=100 mariadb
```

There must be no unresolved startup failures.

### Container isolation

Confirm that each service runs in a dedicated container:

```bash
dc ps -q nginx
dc ps -q wordpress
dc ps -q mariadb
```

Each command should return a distinct container ID.

Inspect their image names, process configurations, and network memberships:

```bash
docker inspect "$(dc ps -q nginx)"
docker inspect "$(dc ps -q wordpress)"
docker inspect "$(dc ps -q mariadb)"
```

Expected results:

- Separate containers.
- Correct custom images.
- Correct network membership.
- Appropriate restart policies.
- No unnecessary privileged execution.

## 4. NGINX and TLS

### HTTPS accessibility

The required website is:

`https://paalexan.42.fr`

Open it in a browser.

Expected result: The WordPress website loads over HTTPS.

From a machine that can reach the VM:

```bash
curl -k -I https://paalexan.42.fr/
```

The `-k` option permits testing a self-signed development certificate. It does not validate certificate trust.

If name resolution is not configured, explicitly supply the VM's reachable IP address:

```bash
curl -k -I \
    --resolve paalexan.42.fr:443:<VM_IP> \
    https://paalexan.42.fr/
```

Replace `<VM_IP>` with the actual address.

Expected result: A successful response or a legitimate application redirect, without a connection failure.

### TLS versions

Test TLS 1.2:

```bash
openssl s_client \
    -connect paalexan.42.fr:443 \
    -servername paalexan.42.fr \
    -tls1_2 \
    -brief </dev/null
```

Test TLS 1.3:

```bash
openssl s_client \
    -connect paalexan.42.fr:443 \
    -servername paalexan.42.fr \
    -tls1_3 \
    -brief </dev/null
```

Expected result: Both protocol versions are accepted.

Also verify that TLS 1.0 and TLS 1.1 are disabled. Use a client capable of attempting these older versions, as modern OpenSSL security policies may reject them locally before a meaningful server negotiation occurs.

Inspect the configured certificate identity:

```bash
openssl x509 \
    -in secrets/tls.crt \
    -noout \
    -subject \
    -dates \
    -ext subjectAltName
```

The certificate must include `paalexan.42.fr` as a valid DNS subject alternative name.

### Published ports

```bash
docker ps --format \
    'table {{.Names}}\t{{.Ports}}'
```

Expected mandatory configuration:

| Service | Published ports |
|---|---|
| NGINX | 443/TCP |
| WordPress | None |
| MariaDB | None |

NGINX must not expose port 80.

### NGINX configuration

Run the syntax check inside the container:

```bash
dc exec -T nginx nginx -t
```

Expected result: NGINX reports a valid configuration.

### Acceptance criteria

- [ ] Domain resolves to the reachable VM address.
- [ ] WordPress is accessible over HTTPS.
- [ ] TLS 1.2 works.
- [ ] TLS 1.3 works.
- [ ] Older TLS versions are rejected.
- [ ] Certificate identity matches the domain.
- [ ] Only port 443 is published for mandatory services.
- [ ] NGINX configuration is valid.
- [ ] NGINX starts without any bonus services.

## 5. WordPress and PHP-FPM

### Website functionality

Verify through the browser:

1. The homepage loads without showing the WordPress installation wizard.
2. `/wp-admin/` is accessible over HTTPS.
3. The administrator logs in, edits an existing page, and the public page reflects the change.
4. The second WordPress account logs in and submits a comment (approve it if moderation requires approval).
5. WordPress can create a post and upload a media file.
6. The post, comment, and uploaded media are visible at their expected URLs.

Record the edited page, post URL, comment, and media URL. After reboot, verify the same content remains present. These browser actions are required even when WP-CLI reports correct account initialization.

### WordPress accounts

The database must contain at least two WordPress users:

- One administrator.
- One non-administrator.

The administrator's username must not contain `admin` or `administrator`, regardless of capitalization.

If WP-CLI is available inside the container:

```bash
dc exec -T -u www-data wordpress \
    wp user list \
    --fields=user_login,roles \
    --path=/var/www/html
```

Adjust the WordPress path or execution user if the implementation uses different locations.

Expected result: Both required accounts are present with their intended roles.

### PHP-FPM

Verify that PHP-FPM is the application's actual main service.

Inspect the container processes:

```bash
dc top wordpress
```

Expected result:

- PHP-FPM is running.
- NGINX is not installed or running inside WordPress.
- FastCGI port 9000 is internal.
- No PHP-FPM port is published on the VM host.

### Acceptance criteria

- [ ] WordPress loads correctly.
- [ ] Administrator login works.
- [ ] Required second account exists.
- [ ] Administrator username follows the subject restriction.
- [ ] Posts and media uploads work.
- [ ] An administrator page edit is publicly visible.
- [ ] The second account can submit a comment that appears after moderation, if applicable.
- [ ] The WordPress installation wizard is not shown after startup.
- [ ] PHP-FPM serves WordPress.
- [ ] WordPress does not run NGINX.
- [ ] WordPress does not expose PHP-FPM externally.

## 6. MariaDB

### Database availability

Inspect MariaDB's status:

```bash
dc ps mariadb
dc logs --tail=100 mariadb
```

Check database authentication through the configured MariaDB client.

Use an interactive password prompt or the configured secret-reading mechanism. Avoid placing passwords directly in shell command arguments.

Verify:

- The WordPress database exists.
- The application database account exists.
- The account has appropriate privileges.
- WordPress can perform normal database operations.
- MariaDB is not exposed through a published host port.

### Database isolation

MariaDB must not contain NGINX or unrelated web services.

Its persistent database directory must be backed by the intended Docker named volume.

### Acceptance criteria

- [ ] MariaDB starts correctly.
- [ ] Database authentication succeeds.
- [ ] WordPress database exists.
- [ ] WordPress database account works.
- [ ] Database privileges are appropriately restricted.
- [ ] MariaDB has no published host port.
- [ ] MariaDB uses its persistent named volume.
- [ ] MariaDB contains no NGINX service.

## 7. Docker networking

Two Docker networks are required by the selected architecture:

| Network | Purpose |
|---|---|
| `app_net` | Web and application communication |
| `data_net` | Internal database and cache communication |

The names may include a Compose project prefix.

### Inspect networks

```bash
docker network ls
docker network inspect <NETWORK_NAME>
```

Inspect a container's network attachments:

```bash
docker inspect \
    --format '{{json .NetworkSettings.Networks}}' \
    "$(dc ps -q wordpress)"
```

Repeat for NGINX and MariaDB.

Expected membership:

| Container | Application | Data |
|---|:---:|:---:|
| NGINX | Yes | No |
| WordPress | Yes | Yes |
| MariaDB | No | Yes |

The data network must have its `Internal` property enabled.

### Service discovery

Verify that WordPress resolves and communicates with the MariaDB service through Docker networking.

Use the container's available diagnostic tools or its actual database client rather than relying only on ICMP ping.

### Forbidden networking

Inspect Compose and container configuration for prohibited mechanisms:

- `network_mode: host`
- Docker `--link`
- Compose `links:`

None may be used.

### Acceptance criteria

- [ ] Both networks exist.
- [ ] Network membership matches the architecture.
- [ ] The data network is internal.
- [ ] Service-name resolution works.
- [ ] Database communication works.
- [ ] No host networking is used.
- [ ] No legacy Docker links are used.
- [ ] Database and cache ports are not published externally.

## 8. Named-volume persistence

> [!IMPORTANT]
> Persistence testing must preserve actual data.
>
> Never use `docker compose down -v`, `docker volume prune`, or manual Docker data-directory deletion during normal validation.

### Inspect volumes

```bash
docker volume ls
```

Inspect MariaDB's mounts:

```bash
docker inspect \
    --format '{{json .Mounts}}' \
    "$(dc ps -q mariadb)"
```

Inspect WordPress's mounts:

```bash
docker inspect \
    --format '{{json .Mounts}}' \
    "$(dc ps -q wordpress)"
```

Identify the actual Docker volume names, then inspect them:

```bash
docker volume inspect <MARIADB_VOLUME>
docker volume inspect <WORDPRESS_VOLUME>
```

Expected properties:

| Property | Expected |
|---|---|
| `Driver` | `local` |
| `Type` in container mounts | `volume` |
| `Mountpoint` | Under `/home/paalexan/data/` |
| Bind-backed mount options | Absent |

For the selected design, ordinary local named volumes should not use bind-backed `device`, `type`, or `o: bind` options.

The WordPress volume must also be shared with NGINX, using read-only access in NGINX.

### Persistence experiment

1. Create a WordPress post with a recognizable title.
2. Upload a test image.
3. Confirm both are visible.
4. Stop the project without deleting volumes.
5. Start it again.
6. Confirm the post and image remain available.
7. Recreate the containers without removing volumes.
8. Confirm the content remains available.

Example operations:

```bash
make down
make up
```

For explicit container recreation, use the project's configured Compose command:

```bash
dc up -d --force-recreate
```

Do not include `--volumes` or other destructive storage options.

### VM reboot experiment

Reboot the VM after ensuring the project is configured for its intended startup behavior.

Once the VM is available, verify container status and application data.

Distinguish between:

- Containers restarting automatically according to Docker restart policies.
- Containers started explicitly through `make up`.

### Acceptance criteria

- [ ] MariaDB uses a Docker named volume.
- [ ] WordPress uses a Docker named volume.
- [ ] Both volumes reside under the required host directory.
- [ ] Neither mandatory volume uses bind-backed storage.
- [ ] NGINX accesses WordPress files read-only.
- [ ] Posts survive container restarts.
- [ ] Media survives container recreation.
- [ ] Data survives a VM reboot.
- [ ] Ordinary shutdown does not delete persistent data.

## 9. Credentials and security

### Repository inspection

Inspect tracked files:

```bash
git ls-files
```

Check the ignore configuration:

```bash
git check-ignore -v srcs/.env
git check-ignore -v secrets/db_password.txt
```

Expected result: The local environment and secret files are ignored.

Also review the repository for accidentally committed passwords, tokens, and private keys.

Do not print discovered secret values into public logs or evaluation reports.

> [!CAUTION]
> `.gitignore` does not remove files that Git already tracks, and deleting a secret from the latest commit does not erase it from previous commits.
>
> Any exposed credential must be revoked or rotated, and the repository history must be assessed before submission.

### Runtime secrets

Inspect which secrets are available to each service.

Expected results:

- Services receive only required credentials.
- Database root credentials are not shared with unrelated services.
- NGINX receives only its necessary TLS material and configuration.
- No credentials are embedded in Dockerfiles or images.
- No secrets are unintentionally exposed through application logs.

### Container privileges

Inspect:

```bash
docker inspect \
    --format '{{.HostConfig.Privileged}}' \
    "$(dc ps -q wordpress)"
```

Expected result: `false`.

Repeat for the other services.

Also inspect unnecessary capabilities, host mounts, host networking, and exposed ports.

### Acceptance criteria

- [ ] No secrets are committed to Git.
- [ ] No credentials are embedded in Dockerfiles.
- [ ] No credentials are exposed through logs.
- [ ] Compose secrets are scoped appropriately.
- [ ] TLS private keys remain local.
- [ ] Containers do not use unnecessary privileges.
- [ ] WordPress administration is authenticated.
- [ ] Database access respects account privileges.

## 10. Processes and restart behavior

Each container must run a genuine foreground service process.

### Inspect processes

```bash
dc top
```

For an individual service:

```bash
docker inspect \
    --format 'PID={{.State.Pid}} Restart={{.HostConfig.RestartPolicy.Name}}' \
    "$(dc ps -q nginx)"
```

Verify:

- The container's main process is its actual service, or a suitable minimal init that correctly manages the service.
- Entrypoint scripts terminate into the intended foreground process.
- Signal handling allows clean shutdown.
- Restart policies meet the subject's crash-recovery requirement.

### Prohibited approaches

Do not use artificial keep-alive mechanisms:

```text id="86kgcv"
tail -f
sleep infinity
while true
```

An actual service event loop, such as the one implemented internally by NGINX or MariaDB, is not a prohibited keep-alive hack.

### Controlled failure test

After confirming that no important operation is in progress, test crash recovery using a non-stateful service such as NGINX.

For example:

```bash
docker kill --signal=KILL "$(dc ps -q nginx)"
```

Inspect its subsequent state:

```bash
dc ps nginx
```

Expected result: Docker's restart policy brings NGINX back automatically.

This is a disruptive test. Do not run it against MariaDB or WordPress while they are performing important writes.

### Acceptance criteria

- [ ] Services run in the foreground.
- [ ] No artificial keep-alive loops are present.
- [ ] Restart policies are configured.
- [ ] NGINX restarts after a simulated crash.
- [ ] Containers stop cleanly under normal operation.
- [ ] Startup scripts preserve existing application data.

## 11. Bonus validation

Bonus testing begins only after the mandatory infrastructure passes.

### Redis

Activate the bonus profile:

```bash
make bonus
```

Verify:

- [ ] Redis runs in its dedicated container.
- [ ] Redis is connected only to the data network.
- [ ] Port 6379 is not published.
- [ ] WordPress object caching is enabled.
- [ ] Cache usage can be demonstrated.
- [ ] WordPress continues working after Redis integration is safely disabled.

Where supported by the installed WordPress plugin:

```bash
dc exec -T -u www-data wordpress \
    wp redis status \
    --path=/var/www/html
```

Do not assume Redis is functioning simply because its container is running.

### FTPS

Use an FTPS-capable client such as FileZilla.

Verify:

- [ ] The FTP container runs independently.
- [ ] Explicit FTPS authentication succeeds.
- [ ] The client negotiates encryption.
- [ ] Upload and download work.
- [ ] Passive-mode data connections succeed.
- [ ] Uploaded files appear in the permitted WordPress directory.
- [ ] Access outside the authorized directory is denied.
- [ ] Unencrypted authentication is rejected.

A simple TLS control-connection probe is:

```bash
openssl s_client \
    -starttls ftp \
    -connect <VM_IP>:21 \
    -brief
```

Replace `<VM_IP>` with the reachable address.

A successful control-channel handshake does not prove passive data transfers work. Test actual file transfers separately.

### Static portfolio

Open:

`https://paalexan.42.fr/showcase/`

Verify:

- [ ] The portfolio loads.
- [ ] HTML, CSS, JavaScript, and images work.
- [ ] Navigation links work.
- [ ] Layout works at different viewport sizes.
- [ ] No PHP runtime is required.
- [ ] The portfolio does not require MariaDB.
- [ ] Stopping the portfolio does not break WordPress.

### Adminer

Activate Adminer:

```bash
make adminer
```

Open:

`https://paalexan.42.fr/adminer/`

Verify:

- [ ] The interface is available when enabled.
- [ ] NGINX authentication protects access.
- [ ] Unauthorized requests are rejected.
- [ ] Valid database credentials work.
- [ ] Database privileges are enforced.
- [ ] Adminer has no independent published port.
- [ ] Disabling Adminer does not disrupt WordPress.

An unauthenticated request should not gain direct access to the database administration interface.

### Monit

Inspect the monitoring service:

```bash
dc --profile bonus ps monit
dc --profile bonus logs --tail=100 monit
```

Verify:

- [ ] Monit runs in the foreground.
- [ ] Healthy services are reported correctly.
- [ ] Failed services are detected.
- [ ] Recovery is detected.
- [ ] Intentionally disabled services are handled appropriately.
- [ ] No Docker socket is mounted.
- [ ] Monit does not require privileged container access.
- [ ] Monitoring does not attempt unauthorized Docker operations.

### Full bonus integration

Start the complete infrastructure:

```bash
make all
```

Inspect its state:

```bash
dc --profile bonus --profile adminer ps
```

Expected result: All eight containers are running, with configured health checks reporting appropriate states.

**Bonus acceptance:**

- [ ] All five bonus objectives work.
- [ ] Every bonus has its own custom Dockerfile.
- [ ] Every bonus runs in a dedicated container.
- [ ] All services work together.
- [ ] Bonus activation does not corrupt mandatory data.
- [ ] Mandatory functionality remains available without bonuses.

## 12. Profile isolation tests

This section verifies the most important architectural guarantee: bonus services must be optional.

### Mandatory-only test

Stop the full stack using the appropriate complete-profile shutdown procedure, then start only the mandatory stack.

For example, after confirming you are operating on the correct Compose project:

```bash
dc --profile bonus --profile adminer down
make up
```

A normal `down` operation preserves named volumes when `-v` is not specified.

Verify that only the intended mandatory services are running.

Test:

- WordPress homepage.
- WordPress administration.
- Database connectivity.
- HTTPS.
- Persistent content.

### Optional routing

Verify that inactive bonus upstreams do not prevent NGINX from starting.

Disabled bonus routes may return a controlled error such as 404 or 503, but they must not make the mandatory application unavailable.

### Redis fallback

Verify that WordPress does not depend on an unavailable Redis server.

The Redis object-cache integration must be disabled or provide a verified fallback when Redis is absent.

### Acceptance criteria

- [ ] Mandatory-only Compose configuration is valid.
- [ ] Mandatory-only startup succeeds.
- [ ] NGINX starts without optional upstreams.
- [ ] WordPress operates without Redis.
- [ ] Bonus routes fail safely when unavailable.
- [ ] Persistent data remains intact across profile changes.

## 13. Clean rebuild verification

A clean rebuild is the final reproducibility test. **This is different from persistence testing**: clean bootstrapping begins without application volumes, whereas persistence checks preserve them and require prior content to remain intact.

The first-run procedure should use the root `make` default target to build and start the mandatory services, not require manual creation of databases, containers, or WordPress users. Validate a fully initialized website with no setup wizard.

An empty-state test is appropriate only on a fresh, isolated, or backed-up VM. Do **not** paste a global Docker removal command into a workstation that hosts unrelated projects. Never use destructive cleanup during a normal application restart.

> [!WARNING]
> Do not destroy the existing working VM or its volumes to perform this test.
>
> Use a separate VM or a clearly isolated test environment.

### Procedure

1. Create a fresh Debian 12 VM.
2. Install Docker Engine and Docker Compose.
3. Configure the required Docker data directory.
4. Obtain the repository source.
5. Create the local `.env` file from its example.
6. Generate fresh credentials and TLS certificates.
7. Build the mandatory images.
8. Start the mandatory stack.
9. Verify WordPress installation and both required users.
10. Enable bonus services.
11. Run all relevant acceptance tests.

The clean rebuild must not require copying an existing container filesystem, database volume, or previously built application image.

A clean rebuild produces a fresh installation. Restoring an earlier installation is a separate operation requiring preserved data.

### Acceptance criteria

- [ ] All infrastructure can be built from source.
- [ ] Required configuration is documented.
- [ ] No undisclosed local files are necessary.
- [ ] No hardcoded VM IP addresses prevent deployment.
- [ ] No existing Docker volumes are assumed.
- [ ] The mandatory stack passes on a fresh VM.
- [ ] Bonus services can be reproduced.
- [ ] The procedure matches the developer documentation.

## 14. Troubleshooting reference

| Symptom | Likely area | First check |
|---|---|---|
| Docker daemon unavailable | Host configuration | `systemctl status docker` |
| Compose validation fails | YAML, profiles, variables | `dc config` |
| Container exits immediately | Entrypoint or service process | `dc logs <service>` |
| MariaDB connection refused | Network or startup readiness | MariaDB health and logs |
| WordPress installation fails | Database, credentials, WP-CLI | WordPress logs |
| NGINX returns 502 | PHP-FPM or FastCGI | NGINX and WordPress logs |
| HTTPS connection refused | VM networking or port publishing | `docker ps` |
| Certificate warning | Certificate trust or identity | Certificate SAN and issuer |
| WordPress data disappears | Volume mounting or initialization | `docker volume inspect` |
| Redis causes WordPress errors | Cache integration or fallback | Redis status and drop-in |
| FTPS connects but transfers fail | Passive data ports or NAT | Passive range and VM forwarding |
| Portfolio assets fail | URL prefix or document root | Browser network requests |
| Adminer unavailable | Profile or NGINX routing | Compose status and NGINX logs |
| Monit reports false failures | Monitoring configuration | Active profiles and check definitions |

### Diagnostic procedure

1. Identify which service or dependency failed.
2. Read the relevant logs.
3. Inspect container state and health.
4. Validate its configuration.
5. Verify network connectivity.
6. Check secrets and filesystem permissions.
7. Correct one issue at a time.
8. Repeat the failed validation step.
9. Record the cause and resolution.

Avoid deleting volumes, rebuilding everything, or changing multiple unrelated settings before understanding the failure.

## 15. Evaluation readiness

The project should be explainable without relying entirely on documentation.

### Essential concepts

- [ ] Virtual machines vs Docker containers.
- [ ] Docker images vs running containers.
- [ ] Dockerfile instructions and image layers.
- [ ] Docker Compose and service dependencies.
- [ ] Docker networks vs host networking.
- [ ] Docker named volumes vs bind mounts.
- [ ] Environment variables vs Docker secrets.
- [ ] NGINX, TLS, and HTTPS.
- [ ] PHP-FPM and FastCGI.
- [ ] MariaDB and WordPress user accounts.
- [ ] PID 1, foreground processes, and signal handling.
- [ ] Restart policies vs health checks.
- [ ] Compose profiles and optional dependencies.

### Practical demonstrations

Be prepared to:

1. Explain the architecture diagram.
2. Build the images through the Makefile.
3. Start and stop the infrastructure.
4. Inspect the running containers.
5. Identify the published ports.
6. Show Docker network membership.
7. Verify both named volumes.
8. Explain how credentials are loaded.
9. Log in to WordPress.
10. Demonstrate data persistence.
11. Explain a Dockerfile and entrypoint.
12. Enable a bonus service.
13. Diagnose a deliberately stopped service.
14. Make and explain a small configuration change.

The subject indicates that a small modification may be requested during peer evaluation. Practice making focused changes and validating the resulting behavior.

### Controlled configuration change and rollback

Verify that a small configuration change can be made without damaging persistent data.

1. Choose a service configuration value that can safely be changed in the development environment.
2. Record the original value, selected source file, and expected behavior.
3. Change one value in its source-controlled configuration (not inside a running container).
4. Rebuild/recreate the affected service using the Makefile or documented Compose command.
5. Prove the new behavior is active using a direct request or service-specific check.
6. Restore the original value, rebuild/recreate, and repeat the baseline check.
7. Verify that both named volumes still exist and previously created WordPress content is unchanged.

If testing port changes, restore the required NGINX port **443** afterward. The final mandatory deployment must never expose port 80 or unrelated published application ports. Record the commands and the result only after the change is exercised.

## 16. Validation record

Use this template after implementing and testing the infrastructure.

| Area | Status | Evidence |
|---|---|---|
| Host VM base provisioning and utilities | Pass | Debian 12.15, kernel 6.1.0-54-amd64; git 2.39.5, make 4.3, curl 7.88.1, ca-certificates, openssl 3.0.22, rsync 3.2.7 installed and verified; locales en_US.UTF-8 and pt_PT.UTF-8 generated; outbound HTTPS operational |
| VM network persistence after reboot | Pass | Networking persisted after November 4, 2026 reboot; enp0s8 retained 192.168.56.10/24; default route retained on enp0s3; SSH accessible |
| Docker Engine and storage configuration | Pass | Docker Engine 29.9.3 active and enabled; Docker Compose 5.7.0 and Buildx 0.38.1 installed; data-root /home/paalexan/data verified with temporary volume under /home/paalexan/data/volumes/ and cleanly removed; hello-world executed successfully |
| Initial source synchronization | Pass | Safe rsync transfer from Ubuntu to /home/paalexan/inception succeeded |
| M1 project foundation and static structure | Pending review | Root Makefile, srcs/docker-compose.yml, srcs/.env.example, .gitignore, scripts/deploy.sh, and custom Dockerfile placeholders established; hardening and review in progress |
| Repository and Dockerfiles | In progress | M1 foundation established; service implementation scheduled for M2 (MariaDB), M3 (WordPress), M4 (NGINX) |
| Default Make target and fresh WordPress initialization | Not tested | |
| Mandatory Compose configuration | Not tested | |
| NGINX and TLS | Not tested | |
| WordPress and PHP-FPM | Not tested | |
| Browser page edit and second-user comment | Not tested | |
| MariaDB | Not tested | |
| Networks and port isolation | Not tested | |
| Named-volume persistence | Not tested | |
| Secrets and permissions | Not tested | |
| Process lifecycle and restarts | Not tested | |
| Redis | Not tested | |
| FTPS | Not tested | |
| Static portfolio | Not tested | |
| Adminer | Not tested | |
| Monit | Not tested | |
| Mandatory-only isolation | Not tested | |
| Clean rebuild | Not tested | |
| Controlled configuration change and rollback | Not tested | |

For each test, record:

- **Status:** Pass, Fail, Blocked, or Not tested.
- **Evidence:** Relevant command output, screenshot, or observable result.
- **Revision:** Git commit being validated.
- **Environment:** VM OS, Docker version, and relevant configuration.
- **Notes:** Failures, deviations, and corrective actions.

> [!NOTE]
> A passing result applies to the revision and environment that were actually tested.
>
> Significant subsequent changes require repeating the affected checks.

## References

- [Inception architecture](ARCHITECTURE.md)
- [Core concepts](CONCEPTS.md)
- [Implementation guide](BUILD_GUIDE.md)
- [Bonus services](BONUS.md)
- [Docker Compose documentation](https://docs.docker.com/compose/)
- [Docker Compose profiles](https://docs.docker.com/compose/how-tos/profiles/)
- [Docker volume inspection](https://docs.docker.com/reference/cli/docker/volume/inspect/)
- [Docker networking](https://docs.docker.com/engine/network/)
- [Docker restart policies](https://docs.docker.com/engine/containers/start-containers-automatically/)
- [NGINX documentation](https://nginx.org/en/docs/)
- [WordPress developer documentation](https://developer.wordpress.org/)
- [MariaDB documentation](https://mariadb.com/docs/server/)
