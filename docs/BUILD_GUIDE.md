# Build Guide

> [!IMPORTANT]
> **Status: Implementation guide**
>
> This document provides the implementation sequence for Inception, based on subject v5.4 and the architecture defined in [ARCHITECTURE.md](ARCHITECTURE.md).
>
> Complete and verify each stage before proceeding. The mandatory infrastructure must work independently before any bonus service is added.

## Overview

Inception is built inside a Debian 12 virtual machine using Docker Engine, Docker Compose, and GNU Make.

The implementation follows this dependency order:

```text
Virtual Machine
    |
    v
Docker Engine + Persistent Storage
    |
    v
Configuration + Secrets + Compose
    |
    v
MariaDB
    |
    v
WordPress + PHP-FPM
    |
    v
NGINX + TLS
    |
    v
Mandatory Validation
    |
    v
Redis / FTPS / Portfolio / Adminer / Monit
    |
    v
Full Validation
```

This order minimizes simultaneous failures. Each service is verified before introducing additional dependencies.

### Implementation checklist

- [x] 1. Prepare the Debian 12 VM.
- [x] 2. Install and configure Docker Engine.
- [x] 3. Configure persistent volume storage.
- [x] 4. Create the project structure.
- [ ] 5. Configure environment variables and secrets (template and Compose declarations created; local credential generation and runtime provisioning pending).
- [x] 6. Define Docker Compose and Make.
- [ ] 7. Implement MariaDB.
- [ ] 8. Implement WordPress and PHP-FPM.
- [ ] 9. Implement NGINX and HTTPS.
- [ ] 10. Validate the mandatory infrastructure.
- [ ] 11. Implement Redis.
- [ ] 12. Implement FTPS.
- [ ] 13. Implement the static portfolio.
- [ ] 14. Implement Adminer.
- [ ] 15. Implement Monit.
- [ ] 16. Perform final validation.

The commands below assume you are working from the repository root unless stated otherwise.

## 1. Prepare the virtual machine

### Requirements

| Component | Selection |
|---|---|
| Hypervisor | VirtualBox |
| Guest OS | Debian 12, minimal installation |
| Architecture | x86-64 |
| Docker | Docker Engine with Compose plugin |
| Shell | POSIX-compatible shell |
| Storage | Sufficient space for Docker images and persistent data |

The current local development VM was configured with 2 virtual CPUs, 3 GB RAM, and a 20 GB dynamically allocated disk. These are not subject requirements. Measure actual disk and memory use as images are built, and increase capacity if necessary.

### Installation

1. Download the Debian 12 installer.
2. Create a virtual machine in VirtualBox.
3. Install a minimal Debian system.
4. Create the intended learner account.
5. Configure administrator privileges.
6. Enable networking.
7. Apply Debian security updates.
8. Install basic administration utilities.

Recommended host utilities include `curl`, `ca-certificates`, `git`, `make`, and `openssl`.

```bash
sudo apt update
sudo apt install -y \
    ca-certificates \
    curl \
    git \
    make \
    openssl
```

> [!NOTE]
> In this observed minimal Debian 12 environment, `ca-certificates` and `openssl` were present from the initial installation. The package manager installed `git`, `make`, and `curl` along with minimal required dependencies (`libcurl4`, `git-man`, `liberror-perl`, and `patch`).

For Docker host administration, use the VM's account with the necessary privileges.

### Verify the environment

```bash
cat /etc/os-release
uname -m
hostname -I
df -h
free -h
dpkg-query -W git make curl ca-certificates openssl
```

**Expected result:**

- Debian 12 (Bookworm).
- Supported CPU architecture (`x86_64`).
- Assigned network addresses (`enp0s3` on NAT and `enp0s8` on host-only).
- Sufficient storage and memory to build container images and run services. Actual resource usage must be monitored and verified during implementation.
- Required packages installed and verified:
  - `git` (version 2.39+)
  - `make` (version 4.3+)
  - `curl` (version 7.88+)
  - `ca-certificates`
  - `openssl` (version 3.0+)

**Observed development VM resources:**

- Virtual disk (`/dev/sda1`): 1.8 GB used out of 19 GB (16 GB available).
- System RAM: 244 MiB used out of 2.9 GiB (2.7 GiB available).

### VM networking

The VM must have network access for installing packages and obtaining source files.

The final website must also be reachable from the browser used for validation.

Possible VirtualBox network configurations include:

| Mode | Characteristics |
|---|---|
| NAT | Simple outbound connectivity; inbound access requires forwarding |
| Bridged | VM obtains connectivity on the surrounding network, if permitted |
| Host-only | Communication with the host, normally without direct internet access |

Select a configuration that provides both package installation access and a reachable HTTPS endpoint.

> [!NOTE]
> The infrastructure must not depend on a particular VM IP address. Network addresses may differ between machines.
>
> Only the local name-resolution and network configuration should need adjustment when rebuilding the VM.

### Recorded local provisioning and SSH access

The current VM is named `42_inception`, runs minimal Debian 12.15 with hostname `inception`, and uses account `paalexan`. Both adapters were observed working:

| VirtualBox adapter | Guest interface | Local address | Purpose |
|---|---|---|---|
| NAT | `enp0s3` | `10.0.2.15/24` via DHCP | Package downloads and outbound connectivity |
| Host-only `vboxnet0` | `enp0s8` | `192.168.56.10/24` assigned manually | SSH and later HTTPS from Ubuntu |

The Ubuntu host's `vboxnet0` address is `192.168.56.1/24`. The only default gateway must remain on the NAT interface. The host-only interface uses no gateway. These addresses describe this installation; they must be adapted if the VM moves to another host or network.

OpenSSH was installed and enabled. A dedicated Ed25519 public key was copied from the Ubuntu host to Debian, and `ssh inception` was successfully tested without a password. The private key must stay on Ubuntu and out of Git.

**Verified:** On November 4, 2026, an authorized `sudo reboot` was executed. Reconnecting from Ubuntu via `ssh inception` immediately succeeded. Verification confirmed that `enp0s8` retained `192.168.56.10/24`, the default route remained on `enp0s3`, and the SSH service was active and enabled.

Before Docker installation, verify from the Ubuntu terminal:

~~~bash
ssh inception 'ip -br address && ip route && systemctl is-active ssh'
~~~

After enabling persistent network configuration, reboot the guest, reconnect with `ssh inception`, and repeat this check. Confirm the default route still uses `enp0s3` and `enp0s8` has `192.168.56.10/24`. Record the outcome. Keep the VirtualBox console available for recovery.

For concise command syntax, see [Command Reference](COMMAND_REFERENCE.md).

**Reference:** [VirtualBox networking documentation](https://www.virtualbox.org/manual/ch06.html)

## 2. Install Docker Engine

Install Docker Engine from Docker's official Debian package repository rather than relying on unrelated or potentially outdated system packages.

Follow the current [Docker installation instructions for Debian](https://docs.docker.com/engine/install/debian/).

The required packages are:

- `docker-ce`
- `docker-ce-cli`
- `containerd.io`
- `docker-buildx-plugin`
- `docker-compose-plugin`

The Docker Compose plugin provides the `docker compose` command.

### Verified installation

The Docker Engine and plugins were installed and verified:

```bash
systemctl is-active docker
docker --version
docker compose version
docker buildx version
docker run --rm hello-world
```

**Verified result:**
- Docker Engine 29.9.3 is active and enabled.
- Docker Compose plugin 5.7.0 is installed.
- Docker Buildx plugin 0.38.1 is installed.
- The `hello-world` test container ran and exited successfully.

> [!WARNING]
> Membership in the `docker` group effectively grants root-level control over the Docker host.
>
> Either use `sudo` for Docker administration or explicitly accept the security implications of granting your VM user Docker access.

**Reference:** [Docker Linux post-installation steps](https://docs.docker.com/engine/install/linux-postinstall/)

## 3. Configure persistent storage

The subject requires two Docker named volumes whose data resides under:

```text
/home/paalexan/data
```

The selected architecture uses Docker Engine's `data-root` setting.

### Configure the Docker daemon

Create the required directory with appropriate permissions.

```bash
sudo install -d -m 0711 /home/paalexan/data
```

Edit `/etc/docker/daemon.json`:

```json
{
  "data-root": "/home/paalexan/data"
}
```

If the file already contains configuration, add the setting without discarding other required options.

Restart Docker:

```bash
sudo systemctl restart docker
```

Verify the effective configuration:

```bash
sudo docker info --format '{{ .DockerRootDir }}'
```

**Expected output:**

```text
/home/paalexan/data
```

> [!IMPORTANT]
> This configuration changes the Docker daemon's storage location. Apply it inside the dedicated Inception VM, not to an unrelated Docker installation.
>
> Configure it before creating project images or volumes. Changing an existing daemon's data directory does not automatically migrate its previous contents.

### Verified named-volume behavior

A temporary volume confirmed Docker's data-root storage behavior:

```bash
sudo docker volume create inception-storage-preflight
sudo docker volume inspect inception-storage-preflight
```

The volume mountpoint was confirmed under `/home/paalexan/data/volumes/inception-storage-preflight/_data`.

Then the temporary test volume was removed:

```bash
sudo docker volume rm inception-storage-preflight
```

Do not delete Docker's data directory manually.

**References:**
- [Docker daemon configuration](https://docs.docker.com/engine/daemon/)
- [Docker volume documentation](https://docs.docker.com/engine/storage/volumes/)

## 4. Prepare the repository structure

Create the application directories within `srcs/`.

```text
inception/
├── Makefile
├── README.md
├── USER_DOC.md
├── DEV_DOC.md
├── .gitignore
├── docs/
│   ├── ARCHITECTURE.md
│   ├── CONCEPTS.md
│   ├── BUILD_GUIDE.md
│   ├── BONUS.md
│   └── VALIDATION.md
├── secrets/
└── srcs/
    ├── docker-compose.yml
    ├── .env
    ├── .env.example
    └── requirements/
        ├── mariadb/
        ├── wordpress/
        ├── nginx/
        └── bonus/
            ├── redis/
            ├── ftp/
            ├── portfolio/
            ├── adminer/
            └── monit/
```

Each service directory will contain its Dockerfile and, when necessary, configuration files and initialization scripts.

For example:

```text
srcs/requirements/mariadb/
├── Dockerfile
├── .dockerignore
├── conf/
└── tools/
```

Place Docker-related configuration within `srcs/`, except the root Makefile and locally stored secrets.

### Configure Git exclusions

The `.gitignore` file must exclude at least:

- `srcs/.env`
- Local secret files.
- TLS private keys and locally generated certificates.
- Temporary development artifacts.

Track `srcs/.env.example` with safe example values.

Verify ignored files before committing:

```bash
git status --short
git check-ignore -v srcs/.env
```

**Expected result:** The local environment file is ignored and no credentials appear in Git's staged changes.

## 5. Configure environment variables and secrets

Separate non-sensitive configuration from credentials.

> [!NOTE]
> **Milestone boundary:** Milestone M1 establishes the non-sensitive configuration template (`srcs/.env.example`) and defines the Compose secret bindings in `srcs/docker-compose.yml`. Actual local credential generation and runtime secret provisioning in `secrets/` are performed during service implementation in Milestones M2 (MariaDB) and M3 (WordPress).

### Environment variables

Create `srcs/.env.example` with the configuration fields required by the services.

A proposed starting contract is:

```dotenv
DOMAIN_NAME=paalexan.42.fr
LOGIN=paalexan

MYSQL_DATABASE=wordpress
MYSQL_USER=wordpress

WP_TITLE=Inception
WP_ADMIN_USER=operator
WP_USER=paalexan
```

Additional variables may be introduced for FTP passive-mode networking and optional services.

Do not put passwords in this example.

Copy the example into the local environment file:

```bash
cp srcs/.env.example srcs/.env
```

### Secret files

Store sensitive values outside Git.

For example:

```text
secrets/
├── db_root_password.txt
├── db_password.txt
├── wp_admin_password.txt
├── wp_user_password.txt
├── ftp_password.txt
├── tls.crt
└── tls.key
```

Generate strong, independent passwords.

For example:

```bash
umask 077
openssl rand -base64 32 > secrets/db_password.txt
```

Repeat using separate passwords for the other accounts.

### Compose secret delivery

Define the required secrets in Docker Compose and grant access only to services that need them.

Inside containers, authorized secrets are made available through paths such as:

```text
/run/secrets/db_password
```

Initialization scripts must read the content from these files rather than embedding credentials in Dockerfiles.

Check file permissions and avoid printing secret values into logs.

> [!CAUTION]
> Docker Compose secrets must not be confused with Docker Swarm secrets.
>
> File-backed Compose secrets provide controlled container access, but the original files must still be secured on the VM host.

**References:**
- [Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)
- [Compose environment variables](https://docs.docker.com/compose/how-tos/environment-variables/)

## 6. Define Docker Compose and Make

Create `srcs/docker-compose.yml`.

Do not implement every service at once. Start with MariaDB, then WordPress, then NGINX. Add optional services only after mandatory validation.

### Compose requirements

For each service, define:

- An explicit service name.
- A custom Dockerfile build context.
- An image name matching the corresponding service.
- An explicit image tag other than `latest`.
- Required environment variables and secrets.
- Necessary Docker networks.
- Required named volumes.
- A restart policy.
- A health check where appropriate.

For example, the service `mariadb` can produce the locally built image `mariadb:inception`. The image repository name matches the service, while `inception` is an explicit, non-`latest` tag.

Use `debian:12` as the initial permitted base image for each Dockerfile. Record and verify the exact base-image revision used.

### Required networks

Define:

```text
app_net
data_net
```

`data_net` must be an internal Docker network.

The mandatory network membership is:

| Service | `app_net` | `data_net` |
|---|:---:|:---:|
| NGINX | Yes | No |
| WordPress | Yes | Yes |
| MariaDB | No | Yes |

### Required volumes

Define:

```text
mariadb_data
wordpress_data
```

Both must use the Docker local named-volume mechanism without bind-backed volume options.

Do not use host directory mounts for the mandatory persistent stores.

### Compose configuration validation

After each change, validate the configuration:

```bash
docker compose \
    --env-file srcs/.env \
    -f srcs/docker-compose.yml \
    config --quiet
```

If Docker requires elevated permissions, use the corresponding privileged invocation.

**Expected result:** Compose validates the configuration without errors.

### Makefile

The root Makefile should provide the following interface:

| Target | Function | Status |
|---|---|---|
| `make` / `make all` / `make up` | Build and start mandatory services | Implemented (M1) |
| `make build` | Build mandatory container images | Implemented (M1) |
| `make restart` | Restart service containers without deleting volumes | Implemented (M1) |
| `make stop` | Stop running containers without removing them | Implemented (M1) |
| `make start` | Start stopped containers | Implemented (M1) |
| `make down` | Stop project containers while preserving named volumes | Implemented (M1) |
| `make status` | Display service status | Implemented (M1) |
| `make logs` | Display service logs | Implemented (M1) |
| `make clean` | Non-destructive cleanup of containers and networks | Implemented (M1) |
| `make re` | Clean containers and rebuild/restart stack (preserves volumes) | Implemented (M1) |
| `make fclean` | Destructive cleanup requiring `CONFIRM_VOLUME_DELETION=yes` | Implemented (M1) |
| `make sync` | Safely synchronize allowlisted source files from Ubuntu to Debian | Implemented (M1) |
| `make bonus` | Enable general bonus services | Future (Milestone M5) |
| `make adminer` | Enable Adminer on demand | Future (Milestone M5) |

Use a shared Compose command definition within the Makefile to avoid duplicating paths and flags.

Runtime targets enforce execution within the Debian VM (`inception`), failing safely if run on Ubuntu. Ordinary shutdown and rebuild (`make re`, `make down`, `make clean`) must not delete persistent volumes. Destructive volume deletion is strictly isolated to `make fclean CONFIRM_VOLUME_DELETION=yes`.

### Service readiness contract (M2 and M3 coordination)

In Milestone M1, Compose declares short-form `depends_on: [mariadb]` without health checks. This enforces container startup order only, without guaranteeing database readiness.
- **Milestone M2 (MariaDB):** Must add a container `healthcheck` testing MariaDB ping (`mariadb-admin ping`).
- **Milestone M3 (WordPress):** Must update `depends_on` to `condition: service_healthy` and implement an application-level wait/retry loop in the WordPress entrypoint before WP-CLI initialization.

**References:**
- [Compose file reference](https://docs.docker.com/reference/compose-file/)
- [Compose profiles](https://docs.docker.com/compose/how-tos/profiles/)
- [GNU Make manual](https://www.gnu.org/software/make/manual/)

## 7. Implement MariaDB

MariaDB is the first application service because WordPress depends on it.

### Files to implement

```text
srcs/requirements/mariadb/
├── Dockerfile
├── .dockerignore
├── conf/
│   └── mariadb.cnf
└── tools/
    └── entrypoint.sh
```

The filenames are proposed conventions. Their responsibilities matter more than the exact names.

### Dockerfile

The image must:

1. Start from Debian 12.
2. Install the Debian MariaDB server packages.
3. Copy only the required configuration and scripts.
4. Prepare the database directories and permissions.
5. Configure the main MariaDB process as the container process.

Do not start MariaDB through `systemctl` inside the container.

### MariaDB configuration

Configure the server to:

- Accept connections from the Docker data network.
- Listen on port 3306.
- Store database files in its persistent volume.
- Avoid unnecessary network exposure.
- Run with appropriate filesystem permissions.

Binding MariaDB to `127.0.0.1` inside its container would prevent WordPress from connecting from another container.

MariaDB must listen on a suitable container interface, while Docker networking restricts who can reach it.

### Initialization

The entrypoint must distinguish between first startup and subsequent startups.

On first startup:

1. Initialize the MariaDB data directory.
2. Start a temporary database server if necessary for bootstrap.
3. Configure the database root account.
4. Create the WordPress database.
5. Create the WordPress database user.
6. Grant the required database privileges.
7. Stop the temporary server cleanly.
8. Execute the normal MariaDB server process.

On subsequent startups:

1. Detect the existing initialized database.
2. Preserve existing databases and users.
3. Start MariaDB normally.

Use the credentials supplied through Docker secrets.

### Health checking

Implement a database readiness check that performs an authenticated query or another reliable check of actual database availability.

A TCP port being open does not prove the database is ready.

### Checkpoint

Verify:

- [ ] MariaDB starts successfully.
- [ ] Its container remains running.
- [ ] The configured database exists.
- [ ] The application account has appropriate privileges.
- [ ] Port 3306 is not published to the VM host.
- [ ] The data directory uses the named volume.
- [ ] Restarting the container preserves the database.

Useful commands:

```bash
docker compose -f srcs/docker-compose.yml ps
docker compose -f srcs/docker-compose.yml logs mariadb
docker volume ls
```

Use the configured Compose environment file when required.

**References:**
- [MariaDB server documentation](https://mariadb.com/docs/server/)
- [MariaDB installation and initialization](https://mariadb.com/docs/server/server-management/install-and-upgrade-mariadb/)
- [Docker startup dependencies](https://docs.docker.com/compose/how-tos/startup-order/)

## 8. Implement WordPress and PHP-FPM

WordPress depends on MariaDB and must not depend on optional Redis availability.

### Files to implement

```text
srcs/requirements/wordpress/
├── Dockerfile
├── .dockerignore
├── conf/
│   └── www.conf
└── tools/
    └── entrypoint.sh
```

### Dockerfile

Build the image from Debian 12.

Install the necessary components:

- PHP-FPM.
- MariaDB-compatible PHP extensions.
- WordPress-required PHP extensions.
- WP-CLI.
- WordPress application files.

Use an explicitly selected WordPress release and verify the integrity of downloaded application artifacts.

Do not use an official prebuilt WordPress Docker image.

> [!NOTE]
> Debian 12 provides PHP 8.2 packages. Confirm that the chosen WordPress release and required plugins support this PHP version before finalizing the image.
>
> Package versions must be recorded during implementation rather than assumed.

### PHP-FPM configuration

Configure PHP-FPM to:

- Run in the foreground.
- Listen on a network-accessible FastCGI port.
- Use appropriate process ownership.
- Access the WordPress named volume.
- Avoid unnecessary privileges.

The planned internal FastCGI port is `9000`.

### WordPress initialization

Use WP-CLI to initialize the application.

The startup logic must:

1. Prepare the WordPress filesystem.
2. Ensure the configuration exists.
3. Wait for MariaDB readiness.
4. Detect an existing WordPress installation.
5. Install WordPress if necessary.
6. Create the required accounts.
7. Preserve existing content and accounts.
8. Execute PHP-FPM in the foreground.

WP-CLI provides the relevant commands:

```text
wp core is-installed
wp core install
wp user create
wp user list
```

Use the correct WordPress path, filesystem permissions, and application user when executing WP-CLI.

Do not expose passwords in debugging output. Where supported, use WP-CLI prompting or another secure secret-file input mechanism.

### Required users

Create two WordPress application users:

| Account | Role |
|---|---|
| `operator` | Administrator |
| `paalexan` | Subscriber or another non-administrator role |

The administrator username must not contain `admin` or `administrator`, regardless of capitalization.

These accounts are separate from MariaDB users.

### Idempotency

A second startup must not:

- Reinstall WordPress.
- Reset its database.
- Recreate existing users.
- Replace existing passwords.
- Remove uploaded content.

### Checkpoint

Verify:

- [ ] PHP-FPM starts correctly.
- [ ] WordPress connects to MariaDB.
- [ ] WP-CLI reports WordPress installed.
- [ ] Both required WordPress users exist.
- [ ] WordPress files use the named volume.
- [ ] The initialization script is safe to rerun.
- [ ] The container does not publish port 9000.

**References:**
- [WordPress requirements](https://wordpress.org/about/requirements/)
- [WP-CLI command reference](https://developer.wordpress.org/cli/commands/)
- [PHP-FPM documentation](https://www.php.net/manual/en/install.fpm.php)

## 9. Implement NGINX and HTTPS

NGINX is the only mandatory externally accessible service.

### Files to implement

```text
srcs/requirements/nginx/
├── Dockerfile
├── .dockerignore
├── conf/
│   └── default.conf
└── tools/
```

### Dockerfile

Build the image from Debian 12 and install NGINX.

Copy the required configuration.

Run NGINX as the main foreground process.

The WordPress volume must be mounted read-only in the NGINX container.

### Generate the development certificate

Create a locally generated certificate for:

```text
paalexan.42.fr
```

For example, a self-signed certificate can be generated using OpenSSL:

```bash
openssl req \
    -x509 \
    -nodes \
    -newkey rsa:3072 \
    -keyout secrets/tls.key \
    -out secrets/tls.crt \
    -days 365 \
    -subj "/CN=paalexan.42.fr" \
    -addext "subjectAltName=DNS:paalexan.42.fr"
```

Protect the private key and supply it to NGINX without embedding it in the image.

A self-signed certificate encrypts traffic but is not automatically trusted by browsers.

### NGINX configuration

Configure NGINX to:

1. Listen on port 443.
2. Accept only TLS 1.2 and TLS 1.3.
3. Use the generated certificate and private key.
4. Serve WordPress through PHP-FPM.
5. Forward PHP requests using FastCGI.
6. Handle normal WordPress permalinks.
7. Prevent unsafe direct access to sensitive files.
8. Avoid resolving unavailable bonus containers at mandatory startup.

The WordPress site URL must use HTTPS.

Ensure that the PHP application receives the required request information, including the original HTTPS scheme and correct script path.

### Local domain resolution

Configure the client machine to resolve:

```text
paalexan.42.fr
```

to the VM's reachable address.

On Linux, this can be done using `/etc/hosts`.

The final IP address depends on the selected VM networking mode.

### Checkpoint

Verify HTTPS access:

```bash
curl -k -I https://paalexan.42.fr/
```

If local DNS has not yet been configured, use `curl --resolve` with the actual VM IP address.

Check NGINX configuration syntax:

```bash
nginx -t
```

Execute this inside the NGINX container or its appropriate test environment.

Verify:

- [ ] NGINX starts with only mandatory services.
- [ ] HTTPS serves the WordPress website.
- [ ] The WordPress administration page is accessible.
- [ ] HTTP port 80 is not published.
- [ ] TLS 1.2 and TLS 1.3 are permitted.
- [ ] Older TLS versions are rejected.
- [ ] Direct external access to PHP-FPM and MariaDB is unavailable.

**References:**
- [NGINX documentation](https://nginx.org/en/docs/)
- [NGINX FastCGI configuration](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html)
- [Mozilla TLS guidelines](https://wiki.mozilla.org/Security/Server_Side_TLS)

## 10. Validate the mandatory infrastructure

Do not proceed to bonus services until the mandatory stack works correctly.

### Mandatory tests

1. Build the three images from source.
2. Start the infrastructure through the Makefile.
3. Confirm all three containers are running.
4. Visit WordPress through HTTPS.
5. Log in using the administrator account.
6. Verify the second WordPress account.
7. Create a test WordPress post.
8. Upload a test media file.
9. Restart the stack.
10. Confirm the post and upload remain available.
11. Recreate the containers without deleting volumes.
12. Confirm the database and website files persist.
13. Inspect the named-volume mountpoints.
14. Verify the absence of published database and FastCGI ports.
15. Confirm that no credentials are tracked in Git.

### Expected behavior

The mandatory WordPress website must remain usable without Redis, FTP, Adminer, Monit, or the static portfolio.

### Failure scenarios

Also test:

- MariaDB is temporarily unavailable.
- WordPress starts after MariaDB.
- NGINX is restarted.
- Individual containers are recreated.
- The VM is rebooted.

Container restart policies should allow recovery from eligible process crashes, while startup scripts must safely handle existing data.

> [!IMPORTANT]
> Use non-destructive operations for persistence testing.
>
> Do not remove named volumes with `down -v` during ordinary validation.

Record the actual results in [VALIDATION.md](VALIDATION.md).

## 11. Implement Redis

Redis is the first bonus because it integrates directly with WordPress.

### Implementation

Create a dedicated Redis Dockerfile using Debian 12.

Install Redis and configure it to:

- Run in the foreground.
- Listen only on the intended Docker network.
- Avoid published host ports.
- Apply appropriate authentication and resource limits.
- Store disposable cached data without requiring a persistent volume.

Connect Redis to `data_net`.

### WordPress integration

Install a compatible Redis object-cache plugin and required PHP extension.

Enable Redis object caching only when Redis is available.

> [!WARNING]
> Some WordPress Redis integrations install a persistent `object-cache.php` drop-in into the WordPress volume.
>
> Simply stopping Redis may cause WordPress errors while that drop-in remains enabled.
>
> Implement an explicit cache-disable or fallback mechanism and verify WordPress independently of Redis.

### Checkpoint

- [ ] Redis runs in its own container.
- [ ] No Redis port is published.
- [ ] WordPress successfully uses Redis object caching.
- [ ] Cached entries can be inspected or tested.
- [ ] Disabling Redis and its WordPress integration preserves website functionality.

**References:**
- [Redis documentation](https://redis.io/docs/latest/)
- [Redis Object Cache plugin](https://wordpress.org/plugins/redis-cache/)

## 12. Implement FTPS

The FTP bonus must access the existing WordPress website volume.

### Implementation

Create a dedicated Dockerfile using Debian 12 and install `vsftpd`.

Configure:

- Explicit FTPS.
- A dedicated FTP account.
- Encrypted authentication and file transfers.
- A restricted WordPress filesystem directory.
- A defined passive-mode port range.
- A reachable passive-mode address.
- Appropriate file ownership and permissions.

The FTP container must not receive access to the MariaDB volume.

### Network considerations

FTP uses separate control and data connections.

Publish only the required control and passive-data ports.

When the VM uses NAT, account for both VirtualBox forwarding and Docker port publishing.

### Checkpoint

Use a compatible FTPS client such as FileZilla.

Verify:

- [ ] Authentication works through TLS.
- [ ] Uploads succeed.
- [ ] Downloads succeed.
- [ ] Uploaded website files appear in the WordPress volume.
- [ ] Attempts to access unauthorized paths fail.
- [ ] Unencrypted authentication is rejected.
- [ ] Passive-mode connections work from the intended client.

**Reference:** [vsftpd project](https://security.appspot.com/vsftpd.html)

## 13. Implement the static portfolio

The static website is a separate bonus service, independent of WordPress.

### Technology

- HTML
- CSS
- JavaScript
- Lighttpd

PHP is not used.

### Implementation

Create a dedicated Debian 12 image containing Lighttpd and the portfolio's static resources.

The website should be:

- Responsive.
- Independent of MariaDB.
- Independent of WordPress.
- Served without a separate published HTTP port.
- Accessible through NGINX under `/showcase/`.

A minimal portfolio can include a short introduction, selected projects, technologies, and relevant external links.

The initial goal is a functional static website, not a complex frontend application.

### Routing

The static website listens on its own internal HTTP port.

NGINX forwards requests to it through the application network.

Account for the `/showcase/` path prefix when serving CSS, JavaScript, images, and navigation links.

The NGINX mandatory configuration must remain valid when this container is absent.

### Checkpoint

- [ ] Static assets load correctly.
- [ ] Internal and external links work.
- [ ] The website is accessible through HTTPS.
- [ ] No PHP runtime is installed or required.
- [ ] The container is independent of WordPress and MariaDB.
- [ ] Disabling the profile does not break NGINX.

**Reference:** [Lighttpd documentation](https://redmine.lighttpd.net/projects/lighttpd/wiki)

## 14. Implement Adminer

Adminer provides optional browser-based MariaDB administration.

### Implementation

Create a dedicated Debian 12 image containing Adminer and PHP-FPM.

Configure:

- Internal FastCGI connectivity.
- Access to both `app_net` and `data_net`.
- NGINX routing under `/adminer/`.
- Additional authentication at NGINX.
- A dedicated `adminer` Compose profile.

Do not publish MariaDB or Adminer's FastCGI port.

The route must handle the application path and PHP script mapping correctly.

### Access policy

Adminer is disabled during normal mandatory operation.

It is enabled explicitly when required.

Use an appropriate database account with the minimum required privileges.

### Checkpoint

- [ ] Adminer starts when its profile is selected.
- [ ] Its interface loads through HTTPS.
- [ ] Additional authentication is required.
- [ ] A permitted database account can connect.
- [ ] Database access follows account privileges.
- [ ] Adminer is unavailable when disabled.
- [ ] Disabling it does not affect WordPress.

**Reference:** [Adminer](https://www.adminer.org/en/)

## 15. Implement Monit

Monit is the selected custom bonus service.

Its purpose is to provide infrastructure availability information without controlling Docker or replacing Docker restart policies.

### Implementation

Create a dedicated Debian 12 image and install Monit.

Configure it to:

- Execute in the foreground.
- Perform periodic service checks.
- Access both application and data networks.
- Log monitoring results.
- Avoid privileged host access.
- Operate without mounting the Docker socket.

Monit's `-I` option supports foreground execution.

### Monitoring targets

| Service | Check |
|---|---|
| NGINX | HTTPS response |
| WordPress | Website availability |
| MariaDB | Database connectivity |
| Redis | Cache connectivity when enabled |
| FTPS | FTP control-port availability |
| Portfolio | HTTP response when enabled |
| Adminer | Application availability when enabled |

The Monit container itself must remain independently observable through Docker health and logging facilities.

### Optional services

An inactive bonus service must not be interpreted as an unexpected failure.

Configure the monitoring rules to reflect the active profile or use an explicit mechanism for distinguishing disabled services from failed services.

### Checkpoint

- [ ] Monit starts correctly.
- [ ] Required services are monitored.
- [ ] Failures are reported accurately.
- [ ] Recovery is reflected in subsequent checks.
- [ ] Disabled services do not produce false failure reports.
- [ ] No Docker socket or privileged container access is required.

**Reference:** [Monit documentation](https://mmonit.com/monit/documentation/monit.html)

## 16. Full-stack validation

After completing the individual services, test them together.

### Functional checks

- [ ] All eight images build from the permitted base distribution.
- [ ] All eight services run in dedicated containers.
- [ ] The mandatory stack works independently.
- [ ] The complete stack starts successfully.
- [ ] WordPress operates correctly through HTTPS.
- [ ] Redis caching works.
- [ ] FTPS transfers files successfully.
- [ ] The portfolio is accessible.
- [ ] Adminer is available on demand.
- [ ] Monit reports service availability.
- [ ] Internal networks enforce the intended boundaries.
- [ ] Secrets and persistent data remain correctly isolated.

### Persistence checks

Create recognizable WordPress content and verify it survives:

1. Individual service restart.
2. Container recreation.
3. Complete stack shutdown and restart.
4. VM reboot.

Inspect the actual named-volume locations and confirm they remain under the required Docker data directory.

### Clean rebuild

Perform a clean rebuild using only:

- Repository files.
- A fresh Debian 12 VM.
- Documented package dependencies.
- Locally created environment configuration.
- Locally generated credentials and certificates.

Do not depend on existing container filesystems or unpublished local artifacts.

A clean rebuild should create a working new installation. Preserving an existing installation additionally requires its persistent volume data.

### Defense preparation

Be able to explain and demonstrate:

- How Docker differs from a VM.
- How images and containers relate.
- Why each service has its own container.
- How Docker networking works.
- Why only NGINX publishes HTTPS.
- How NGINX communicates with PHP-FPM.
- How WordPress communicates with MariaDB.
- Why named volumes preserve data.
- How Docker secrets differ from environment variables.
- How PID 1 and foreground processes work.
- How service health differs from container state.
- How the bonus services are isolated from mandatory functionality.

Practice making small configuration changes and verifying the results without relying on memorized commands.

Detailed tests and troubleshooting procedures belong in [VALIDATION.md](VALIDATION.md).

## Troubleshooting approach

When a stage fails, identify the failing layer before making changes.

| Symptom | Inspect first |
|---|---|
| Docker daemon unavailable | Docker systemd service and daemon logs |
| Compose configuration error | `docker compose config` |
| Image build failure | Dockerfile, build context, package installation |
| Container exits immediately | Entrypoint, main process, logs |
| Database connection failure | MariaDB health, DNS, credentials, network membership |
| WordPress installation failure | Database readiness, WP-CLI, permissions |
| NGINX returns 502 | PHP-FPM availability and FastCGI configuration |
| Browser cannot reach website | VM networking, local DNS, published port 443 |
| TLS certificate warning | Certificate trust, hostname, validity |
| WordPress files disappear | Named-volume configuration and initialization |
| Redis breaks WordPress | Object-cache drop-in and fallback configuration |
| FTPS connection fails | Passive-mode ports, advertised address, TLS |
| Bonus profile breaks mandatory stack | Compose dependencies and optional NGINX upstreams |

### General diagnostic sequence

1. Confirm the VM is running and reachable.
2. Confirm Docker Engine is healthy.
3. Validate the Compose configuration.
4. Inspect container status and health.
5. Read logs for the failing service.
6. Confirm its network membership.
7. Verify configuration, permissions, and secrets.
8. Test dependencies individually.
9. Change one thing at a time.
10. Repeat the relevant checkpoint.

Avoid restarting or recreating everything before identifying the cause. Doing so can hide the original failure.

## References

### Core infrastructure

- [Debian documentation](https://www.debian.org/doc/)
- [Docker Engine installation](https://docs.docker.com/engine/install/debian/)
- [Dockerfile reference](https://docs.docker.com/reference/dockerfile/)
- [Docker Compose documentation](https://docs.docker.com/compose/)
- [Docker networking](https://docs.docker.com/engine/network/)
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [Docker secrets](https://docs.docker.com/compose/how-tos/use-secrets/)

### Application services

- [NGINX documentation](https://nginx.org/en/docs/)
- [WordPress developer documentation](https://developer.wordpress.org/)
- [WP-CLI](https://developer.wordpress.org/cli/commands/)
- [PHP-FPM](https://www.php.net/manual/en/install.fpm.php)
- [MariaDB](https://mariadb.com/docs/server/)

### Bonus services

- [Redis](https://redis.io/docs/latest/)
- [vsftpd](https://security.appspot.com/vsftpd.html)
- [Lighttpd](https://redmine.lighttpd.net/projects/lighttpd/wiki)
- [Adminer](https://www.adminer.org/en/)
- [Monit](https://mmonit.com/monit/documentation/monit.html)

---

**Related documentation:**

- [Architecture](ARCHITECTURE.md)
- [Concepts](CONCEPTS.md)
- [Bonus implementation](BONUS.md)
- [Validation](VALIDATION.md)
