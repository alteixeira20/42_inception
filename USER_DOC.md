# User Documentation

> [!IMPORTANT]
> **Status: User and administrator guide**
>
> This document explains how to operate the Inception infrastructure, access its services, manage credentials, and verify that everything is functioning correctly.
>
> It describes the intended interface defined in [ARCHITECTURE.md](docs/ARCHITECTURE.md). Commands and expected behavior must be verified after implementation.

## Overview

Inception provides a containerized WordPress website, backed by MariaDB and served securely through NGINX.

The infrastructure runs inside a Debian 12 virtual machine and is managed using Docker Compose and GNU Make.

### Available services

| Service | Purpose | Availability |
|---|---|---|
| WordPress | Main website and content management | Mandatory |
| NGINX | Secure HTTPS access | Mandatory |
| MariaDB | Website database | Mandatory |
| Redis | WordPress object caching | Bonus |
| FTPS | Secure website file transfers | Bonus |
| Portfolio | Independent static developer website | Bonus |
| Adminer | Database administration interface | On demand |
| Monit | Infrastructure availability monitoring | Bonus |

The mandatory website presents the Inception infrastructure. The independent static website serves as a developer portfolio.

### Access points

| Interface | Address |
|---|---|
| WordPress website | `https://paalexan.42.fr/` |
| WordPress administration | `https://paalexan.42.fr/wp-admin/` |
| Static portfolio | `https://paalexan.42.fr/showcase/` |
| Adminer | `https://paalexan.42.fr/adminer/` |

The portfolio and Adminer are available only when their respective services are enabled.

Monit is accessed through its configured management and diagnostic commands. No public monitoring dashboard is required.

> [!NOTE]
> The domain resolves to the virtual machine's local IP address. The website is not automatically accessible from the public internet.
>
> The client device must be able to reach the VM and resolve `paalexan.42.fr` correctly.

## 1. Starting the infrastructure

Open a terminal in the root directory of the Inception project.

### Start mandatory services

```bash
make up
```

This builds and starts:

- NGINX
- WordPress with PHP-FPM
- MariaDB

Once startup completes, open:

`https://paalexan.42.fr/`

The main WordPress website should be accessible.

### Build and start the infrastructure

```bash
make all
```

This builds and starts the mandatory infrastructure (NGINX, WordPress, MariaDB). `make up` and `make` serve as equivalent targets.

Optional bonus services (Redis, FTPS, static portfolio, Adminer, Monit) belong to future Milestone M5 and are not yet implemented in M1.

### Check service status

```bash
make status
```

Expected mandatory services:

```text
nginx
wordpress
mariadb
```

With the complete stack enabled, all eight services should be present.

A container being listed as running does not necessarily mean its application is ready. Confirm website accessibility and check service health when diagnosing problems.

## 2. Stopping and restarting

### Stop the infrastructure

```bash
make down
```

The intended Makefile contract is to stop and remove the project's containers and networks while preserving named volumes.

Website content and database records must remain available after the next startup.

### Restart services

```bash
make restart
```

Use this to restart the selected infrastructure without intentionally deleting persistent data.

### Inspect logs

```bash
make logs
```

Logs can reveal startup failures, connection problems, and application errors.

> [!WARNING]
> Never use `docker compose down -v` or `docker volume prune` during ordinary operation.
>
> Those commands can remove persistent data. Normal project shutdown must preserve the WordPress and MariaDB named volumes.

<details>
<summary><strong>What happens when the infrastructure stops?</strong></summary>

Stopping the containers ends their running processes, but does not automatically remove their persistent named volumes.

The infrastructure separates:

- **Containers:** Running application environments.
- **Images:** Templates used to create containers.
- **Volumes:** Persistent WordPress and database storage.

When the stack restarts, WordPress and MariaDB reconnect to their existing data.

Removing a named volume is a separate operation and may permanently delete its contents.

**Reference:** [Docker volumes](https://docs.docker.com/engine/storage/volumes/)

</details>

## 3. Using WordPress

WordPress provides the main website and content management interface.

### Access the website

Open:

`https://paalexan.42.fr/`

The homepage presents the Inception infrastructure.

Visitors can view publicly available content without signing in.

### Access administration

Open:

`https://paalexan.42.fr/wp-admin/`

Sign in using the WordPress administrator credentials configured during installation.

The initial account names are determined by `srcs/.env`. The proposed defaults are:

| Account | Role | Purpose |
|---|---|---|
| `operator` | Administrator | Website management |
| `paalexan` | Subscriber | Non-administrative account |

Actual account names may differ if the local configuration has been changed.

The administrator username must not contain `admin` or `administrator`, regardless of capitalization.

### Common administration tasks

Through the WordPress dashboard, authorized users can:

- Create, edit, and publish pages or posts.
- Upload and manage media.
- Manage permitted website settings.
- Create and manage users according to their role.
- Review installed themes and plugins.
- Update content displayed on the website.

Users should operate with the least privileged role appropriate to their responsibilities.

<details>
<summary><strong>WordPress user roles</strong></summary>

WordPress provides several built-in roles, including:

| Role | Typical responsibility |
|---|---|
| Administrator | Full administration of a standard WordPress site |
| Editor | Manage and publish content |
| Author | Publish and manage their own posts |
| Contributor | Draft content for review |
| Subscriber | Access account-level features |

Roles control application permissions and are separate from MariaDB database privileges.

**Reference:** [WordPress roles and capabilities](https://wordpress.org/documentation/article/roles-and-capabilities/)

</details>

## 4. Managing credentials

Credentials are generated and stored locally. They must never be committed to Git.

### Credential locations

The selected implementation uses the repository's ignored `secrets/` directory and `srcs/.env` file.

| Location | Purpose |
|---|---|
| `srcs/.env` | Non-sensitive configuration and account identifiers |
| `secrets/db_root_password.txt` | MariaDB root credential |
| `secrets/db_password.txt` | WordPress database credential |
| `secrets/wp_admin_password.txt` | Initial WordPress administrator credential |
| `secrets/wp_user_password.txt` | Initial secondary WordPress user credential |
| `secrets/ftp_password.txt` | FTPS account credential |
| `secrets/tls.crt` | Development TLS certificate |
| `secrets/tls.key` | Development TLS private key |

Additional bonus-specific credentials, including Adminer access protection and Redis authentication when configured, must follow the same secret-management policy.

Only authorized administrators should be able to access sensitive files.

### Credential safety

- Keep secret files outside Git.
- Restrict filesystem access.
- Avoid displaying passwords in terminal logs or screenshots.
- Never share the MariaDB root credential for ordinary WordPress administration.
- Use independent credentials for different services.
- Do not regenerate passwords for existing accounts without performing a proper rotation.

> [!CAUTION]
> Replacing a password file does not automatically change the corresponding password in an initialized application.
>
> Credential rotation requires updating the application or database account as well as the stored secret.

<details>
<summary><strong>How are credentials delivered to containers?</strong></summary>

The infrastructure uses Docker Compose secrets.

A service receives only the secrets assigned to it. Inside an authorized container, a secret is normally available under:

```text
/run/secrets/
```

The service reads the corresponding file during configuration or initialization.

This reduces accidental exposure compared with embedding credentials directly in Dockerfiles or application configuration committed to Git.

**Reference:** [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)

</details>

## 5. Checking infrastructure health

### Basic health checks

Run:

```bash
make status
```

Then verify the website:

```bash
curl -k -I https://paalexan.42.fr/
```

A successful response or expected application redirect indicates that the HTTPS endpoint is reachable.

The `-k` option skips certificate trust verification and is intended only for local testing with a self-signed development certificate.

For normal HTTPS access, the certificate should be validated against a trusted certificate authority or an explicitly trusted local certificate.

### Check container status directly

If the Makefile status command is insufficient, Docker Compose can provide additional information:

```bash
docker compose \
    --env-file srcs/.env \
    -f srcs/docker-compose.yml \
    --profile bonus \
    --profile adminer \
    ps
```

Check the status of the services that are expected to be active.

| Service | Expected indication |
|---|---|
| NGINX | Running and accepting HTTPS |
| WordPress | PHP-FPM running and website available |
| MariaDB | Running and accepting database connections |
| Redis | Cache available when enabled |
| FTPS | Accepting authenticated encrypted transfers |
| Portfolio | Serving static content when enabled |
| Adminer | Available only when explicitly enabled |
| Monit | Running and reporting service availability |

### View service logs

```bash
make logs
```

For service-specific inspection, use Docker Compose logs with the corresponding service name.

For example:

```bash
docker compose \
    --env-file srcs/.env \
    -f srcs/docker-compose.yml \
    logs --tail=100 wordpress
```

Do not include sensitive values when sharing logs.

<details>
<summary><strong>Container state vs application health</strong></summary>

A container may be running even when the application inside it cannot perform its intended function.

For example:

- NGINX may be running while PHP-FPM is unavailable.
- WordPress may be running while MariaDB is unreachable.
- Redis may be running while WordPress caching is disabled.

Use actual application requests and service health checks to confirm functionality.

**Reference:** [Docker Compose startup order and readiness](https://docs.docker.com/compose/how-tos/startup-order/)

</details>

## 6. Using optional services

<details>
<summary><strong>Redis: WordPress caching</strong></summary>

Redis improves WordPress performance by storing reusable application objects in memory.

It operates automatically after the WordPress object-cache integration has been configured and enabled.

Redis does not have a public user interface in this project.

Administrators can verify its status through the WordPress cache integration and service logs.

**Important:** WordPress must remain functional when Redis is disabled. The object-cache integration must be deactivated or have a verified fallback when the Redis service is unavailable.

**Reference:** [Redis Object Cache](https://wordpress.org/plugins/redis-cache/)

</details>

<details>
<summary><strong>FTPS: Secure file transfers</strong></summary>

The FTP bonus provides encrypted file transfers to an authorized directory within the WordPress website volume.

Use an FTPS-compatible client such as FileZilla.

Connection settings:

| Setting | Value |
|---|---|
| Host | VM's reachable IP address or configured hostname |
| Port | `21` |
| Protocol | FTP |
| Encryption | Require explicit FTP over TLS |
| Authentication | Dedicated FTP account |
| Data mode | Passive |

The FTP credentials are stored locally according to the secret-management configuration.

The client must be able to reach the server's configured passive data-port range.

Uploaded files must remain within the account's permitted directory.

> [!WARNING]
> FTPS must not grant unrestricted access to the complete WordPress installation or MariaDB files.
>
> Do not use the FTP account for database administration.

**Reference:** [FileZilla documentation](https://wiki.filezilla-project.org/Documentation)

</details>

<details>
<summary><strong>Static portfolio</strong></summary>

When enabled, the independent static website is available at:

`https://paalexan.42.fr/showcase/`

It presents developer information, selected projects, and relevant technical work.

The portfolio is separate from WordPress:

- No WordPress account is required.
- No MariaDB connection is required.
- Its content is packaged into its own container image.
- Ordinary visitors do not need an administration account.

Changes to the portfolio's source files may require rebuilding its container image.

</details>

<details>
<summary><strong>Adminer: Database administration</strong></summary>

Adminer is disabled by default.

Enable it with:

```bash
make adminer
```

Then open:

`https://paalexan.42.fr/adminer/`

Access requires two separate authentication steps:

1. NGINX-level access authentication.
2. MariaDB account authentication within Adminer.

Use a database account with privileges appropriate to the intended operation.

Adminer can inspect and modify database records, so access should be limited to authorized administrators.

When administrative work is complete, disable Adminer using the project's documented service-management procedure.

> [!CAUTION]
> Direct database changes can corrupt WordPress content or settings.
>
> Prefer the WordPress administration interface for ordinary content management. Perform database-level modifications only when necessary and with appropriate recovery measures.

**Reference:** [Adminer](https://www.adminer.org/en/)

</details>

<details>
<summary><strong>Monit: Infrastructure monitoring</strong></summary>

Monit provides additional service availability monitoring.

It checks the expected state of the infrastructure and reports failures or recoveries through its configured output.

Monit does not require privileged Docker access and does not directly restart other containers.

Administrators can inspect the monitoring logs:

```bash
docker compose \
    --env-file srcs/.env \
    -f srcs/docker-compose.yml \
    --profile bonus \
    logs --tail=100 monit
```

Inactive optional services should not be reported as unexpected failures.

Monit supplements Docker health checks and restart policies. It does not replace them.

**Reference:** [Monit manual](https://mmonit.com/monit/documentation/monit.html)

</details>

## 7. Persistent data and recovery

WordPress content and MariaDB records are stored in Docker named volumes.

| Volume | Contents |
|---|---|
| `wordpress_data` | WordPress files, plugins, themes, and uploads |
| `mariadb_data` | WordPress database and MariaDB files |

The volume data resides beneath:

`/home/paalexan/data`

The exact Docker-managed volume paths can be inspected using `docker volume inspect`.

### What survives a restart?

Under normal operation:

- Published WordPress content remains available.
- WordPress accounts remain configured.
- Uploaded files remain available.
- Database records remain intact.
- Ordinary container recreation does not delete named volumes.

### What is not guaranteed?

Named volumes do not provide independent backups.

Data may be lost if:

- A volume is explicitly deleted.
- The VM's virtual disk is lost or corrupted.
- Application data is deleted or corrupted.
- A destructive operation removes the stored files.

The selected custom bonus is monitoring, not backup automation. Do not assume that automatic backups exist.

> [!IMPORTANT]
> Before destructive maintenance, preserve a consistent MariaDB backup, the WordPress files, and the credentials required for recovery.
>
> A WordPress content export alone is not necessarily a complete database and file backup.

For backup and restoration procedures, consult [DEV_DOC.md](DEV_DOC.md) and the appropriate database documentation.

## 8. Troubleshooting

| Problem | Recommended first action |
|---|---|
| Website does not load | Check VM networking and `make status` |
| Domain does not resolve | Verify local DNS or `/etc/hosts` |
| HTTPS connection refused | Verify NGINX and port 443 |
| Browser reports certificate warning | Verify certificate identity and trust |
| WordPress returns an error | Inspect WordPress and MariaDB logs |
| WordPress login fails | Confirm account name and credentials |
| WordPress reports database errors | Check MariaDB availability |
| Uploaded content is missing | Inspect WordPress persistence and volume mounts |
| Portfolio unavailable | Check bonus activation and routing |
| Adminer unavailable | Check its profile and access authentication |
| FTPS connects but cannot transfer | Check passive ports and VM networking |
| Redis-related errors | Check cache integration and Redis availability |
| Monit reports a failure | Verify the affected service independently |

### Recommended diagnostic sequence

1. Confirm the VM is running.
2. Check the project's service status.
3. Open the main WordPress website.
4. Inspect the failing service's logs.
5. Verify its dependencies.
6. Check networking and credentials where relevant.
7. Correct the identified problem.
8. Repeat the failed operation.

Avoid deleting persistent volumes or recreating unrelated services as an initial troubleshooting step.

### When to use developer documentation

Use [DEV_DOC.md](DEV_DOC.md) for:

- Configuring the VM.
- Installing Docker.
- Building service images.
- Editing Compose and Make configuration.
- Managing containers and volumes.
- Performing development and diagnostic operations.

For detailed test procedures, see [VALIDATION.md](docs/VALIDATION.md).

## 9. Quick reference

| Task | Command or address | Status |
|---|---|---|
| Start mandatory services | `make up` / `make all` | Implemented (M1) |
| Stop infrastructure (preserves data) | `make down` | Implemented (M1) |
| Restart infrastructure | `make restart` | Implemented (M1) |
| Rebuild and restart (preserves data) | `make re` | Implemented (M1) |
| Check service status | `make status` | Implemented (M1) |
| View logs | `make logs` | Implemented (M1) |
| Non-destructive cleanup | `make clean` | Implemented (M1) |
| Destructive cleanup (requires confirmation) | `make fclean CONFIRM_VOLUME_DELETION=yes` | Implemented (M1) |
| Deploy from Ubuntu to Debian | `make sync` | Implemented (M1) |
| Start general bonuses | `make bonus` | Future (Milestone M5) |
| Enable Adminer | `make adminer` | Future (Milestone M5) |
| Open WordPress | `https://paalexan.42.fr/` | Planned |
| Open WordPress administration | `https://paalexan.42.fr/wp-admin/` | Planned |
| Open static portfolio | `https://paalexan.42.fr/showcase/` | Planned (M5) |
| Open Adminer | `https://paalexan.42.fr/adminer/` | Planned (M5) |

> [!NOTE]
> The Makefile commands are the documented interface intended for the completed implementation. Their actual behavior must be checked once the Makefile and Compose configuration are implemented.

## References

### Project documentation

- [README](README.md)
- [Developer documentation](DEV_DOC.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Core concepts](docs/CONCEPTS.md)
- [Build guide](docs/BUILD_GUIDE.md)
- [Bonus services](docs/BONUS.md)
- [Validation](docs/VALIDATION.md)

### External documentation

- [Docker Compose](https://docs.docker.com/compose/)
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [WordPress documentation](https://wordpress.org/documentation/)
- [WordPress administration](https://wordpress.org/documentation/article/administration-screens/)
- [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)
- [Adminer](https://www.adminer.org/en/)
- [Monit](https://mmonit.com/monit/documentation/monit.html)
