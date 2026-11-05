# Developer Documentation

> [!IMPORTANT]
> **Status: Developer setup and operations specification**
>
> This document describes how to configure, build, operate, and maintain the Inception infrastructure from a clean environment.
>
> The infrastructure follows [ARCHITECTURE.md](docs/ARCHITECTURE.md) and Inception subject v5.4. Commands and paths represent the intended implementation and must be verified once the services are built.
>
> For the educational implementation sequence, see [BUILD_GUIDE.md](docs/BUILD_GUIDE.md).

## Overview

Inception is a Docker Compose infrastructure running inside a Debian 12 virtual machine.

It contains three mandatory services and five optional bonus services.

| Service | Technology | Availability |
|---|---|---|
| `nginx` | NGINX | Mandatory |
| `wordpress` | WordPress + PHP-FPM | Mandatory |
| `mariadb` | MariaDB | Mandatory |
| `redis` | Redis | Bonus |
| `ftp` | ProFTPD + FTPS | Bonus |
| `showcase` | NGINX | Bonus |
| `adminer` | Adminer + PHP-FPM | Bonus |
| `monitor` | Monit | Bonus |

The mandatory application is available at:

`https://paalexan.42.fr`

NGINX is the only externally accessible HTTP(S) service. FTPS requires additional ports when its bonus profile is enabled.

### Architecture principles

- Each service runs in a dedicated container.
- Every service uses a custom Dockerfile based on Debian 12.
- Docker Compose defines the infrastructure.
- The root Makefile provides lifecycle commands.
- Services communicate through isolated Docker bridge networks.
- MariaDB and WordPress use Docker named volumes.
- Credentials and private keys remain outside Git.
- Bonus services remain optional.

## 1. Prerequisites

### Host environment

| Requirement | Configuration |
|---|---|
| Virtualization | VirtualBox |
| Guest OS | Debian 12 (Bookworm) |
| Architecture | x86-64 |
| Container runtime | Docker Engine |
| Orchestration | Docker Compose plugin |
| Automation | GNU Make |
| Local domain | `paalexan.42.fr` |
| Persistent storage | `/home/paalexan/data` |

The current local VM uses 2 virtual CPUs, 3 GB RAM, and a 20 GB dynamically allocated virtual disk. These are development choices, not subject-mandated limits. Check actual resource use when the stack is built and increase capacity if needed.

The VM must provide:

- Network connectivity for package installation.
- Administrative access for Docker setup.
- Sufficient disk space for images and volumes.
- A reachable address for HTTPS and optional FTPS connections.

> [!NOTE]
> VirtualBox is the selected development hypervisor, not an application dependency. The project must also run on another compatible Linux VM when rebuilt from source.

### Current local VirtualBox setup

The following observations describe the local Debian VM, not requirements for other machines:

| Property | Value | Status |
|---|---|---|
| VirtualBox VM name | `42_inception` | Created |
| Guest OS | Debian 12.15 (Bookworm), minimal, no desktop | Installed |
| Debian hostname and user | `inception`, `paalexan` | Working |
| vCPUs, RAM, virtual disk | 2, 3 GB, 20 GB dynamically allocated | Configured |
| Adapter 1 | NAT, guest `enp0s3`, DHCP (`10.0.2.15/24` observed) | Working |
| Adapter 2 | Host-only `vboxnet0`, guest `enp0s8` | Working |
| Host-only IPv4 | Ubuntu `192.168.56.1/24`; Debian `192.168.56.10/24` | Working (verified persistent) |
| SSH | OpenSSH, `ssh inception`, dedicated Ed25519 public key | Verified accessible after reboot |
| Host-only IP after reboot | Persistent `enp0s8` configuration | **Verified persistent (reboot Nov 4, 2026)** |
| Host utilities | `git`, `make`, `curl`, `ca-certificates`, `openssl`, `rsync 3.2.7` | **Installed and verified** |
| Locales | `en_US.UTF-8`, `pt_PT.UTF-8` | **Generated and verified** |
| Docker Engine | 29.9.3 (`data-root: /home/paalexan/data`) | **Active and enabled** |
| Docker Compose | 5.7.0 | **Installed and verified** |
| Docker Buildx | 0.38.1 | **Installed and verified** |
| Application stack | NGINX, WordPress, MariaDB | Implementation pending |

The NAT interface owns the default gateway (`10.0.2.2`). The host-only interface should have **no** gateway or DNS configuration. This prevents competing default routes.

The guest uses Debian's `ifupdown`, with `/etc/network/interfaces` sourcing `/etc/network/interfaces.d/*`. The host-only IPv4 address was initially assigned through `ip addr add`, which does not persist across reboots. The persistent configuration file `/etc/network/interfaces.d/enp0s8` is in place:

~~~ini
auto enp0s8
iface enp0s8 inet static
    address 192.168.56.10
    netmask 255.255.255.0
~~~

Read it back and validate before rebooting:

~~~bash
cat /etc/network/interfaces.d/enp0s8
/sbin/ifquery enp0s8
ip route
~~~

> [!NOTE]
> In this observed Debian 12 environment, `/sbin` and `/usr/sbin` are not in the non-root user `PATH` for non-interactive SSH commands. Invoke `ifquery` with its absolute path `/sbin/ifquery` or run it with administrative privileges.

On November 4, 2026, an authorized `sudo reboot` was executed. Reconnecting from Ubuntu via `ssh inception` immediately succeeded. Verification confirmed that `enp0s8` retained `192.168.56.10/24`, the default route remained on `enp0s3`, and the SSH service was active and enabled.

On Ubuntu, the SSH alias points to `192.168.56.10` and selects `~/.ssh/id_ed25519_inception`. Its private key stays **outside this repository**, and the public key was installed on the guest with `ssh-copy-id`. The dedicated key has no passphrase to support local, non-interactive tooling, so restrict host-account and key-file access. Passwordless SSH does **not** imply passwordless `sudo`.

For essential syntax and diagnostics, see [Command Reference](docs/COMMAND_REFERENCE.md).

### Required host utilities

The essential administration and build utilities are installed and verified inside Debian:

| Package | Installed version | Origin | Role in Inception stack |
|---|---|---|---|
| `git` | 2.39.5 (`1:2.39.5-0+deb12u3`) | Debian Bookworm main | Inspect repository state, branch tracking, clean commit hashes |
| `make` | 4.3 (`4.3-4.1`) | Debian Bookworm main | Execute root `Makefile` targets to build, orchestrate, and clean containers |
| `curl` | 7.88.1 (`7.88.1-10+deb12u15`) | Debian Bookworm main | Command-line HTTP/HTTPS health checks, status verification, header inspection |
| `ca-certificates` | `20250419~deb12u2` | Base installation | System trust store for authenticating remote TLS certificates during downloads |
| `openssl` | 3.0.22 (`3.0.22-1~deb12u2`) | Base installation | Generate self-signed TLS certificates for NGINX/FTPS and inspect cipher suites |
| `rsync` | 3.2.7 (`3.2.7-1`) | Debian Bookworm main | Safe synchronization of project source files from Ubuntu to Debian |

In this observed Debian 12 environment, `ca-certificates` and `openssl` were already present from the initial installation. Packages `git`, `make`, `curl`, and `rsync` (along with dependencies `libcurl4`, `git-man`, `liberror-perl`, and `patch`) were installed from official Debian repositories. Locales `en_US.UTF-8` and `pt_PT.UTF-8` are generated.

Installation command inside Debian:

```bash
sudo apt update
sudo apt install -y \
    ca-certificates \
    curl \
    git \
    make \
    openssl \
    rsync
```

Verification command:

```bash
dpkg-query -W git make curl ca-certificates openssl rsync
```

Operational tests verified that:
- `git --version` reports `git version 2.39.5`.
- `make --version` reports `GNU Make 4.3`.
- `curl --version` reports `curl 7.88.1` with OpenSSL 3.0.22 and HTTP/2 support.
- `openssl version` reports `OpenSSL 3.0.22`.
- `rsync --version` reports `rsync version 3.2.7 protocol version 32`.
- `locale` verifies `en_US.UTF-8` and `pt_PT.UTF-8` are active and available.
- `curl -sI https://www.debian.org` successfully negotiates TLS and returns HTTP/2 200 without insecure flags.
- Initial documentation synchronization from Ubuntu to `/home/paalexan/inception` succeeded.

#### Resource measurements

| Resource | Before package installation | After package installation | Observed delta |
|---|---|---|---|
| Root partition (`/dev/sda1`) | 1.7 GB used / 16 GB free (10%) | 1.8 GB used / 16 GB free (10%) | ~100 MB used (packages and cache) |
| System RAM (`free -h`) | 231 MiB used / 2.7 GiB available | 243 MiB used / 2.7 GiB available | +12 MiB transient cache |

#### Sudo authentication boundary

The `paalexan` user belongs to the `sudo` group, but `sudo` requires password authentication. In accordance with safety rules:
- No passwordless sudo configuration is permitted.
- Passwords are never passed to automated tools or stored in configuration files.
- Package operations requiring elevated privileges are authorized interactively from the user's secure terminal.

### Development workflow assessment

Three development architectures were evaluated for coordinating the Ubuntu host and Debian VM:

1. **Clone the repository inside Debian and develop through SSH:**
   - *Considerations:* While secure authentication alternatives such as SSH agent forwarding or read-only tokens exist without storing long-term private keys in the VM, running all Git operations inside Debian separates version control from host-based tools and duplicates repository storage on the guest.
2. **Maintain source files on Ubuntu and synchronize to Debian (Recommended):**
   - *Advantages:* Ubuntu remains the single source of truth for Git history, branches, commits, and PRs. No GitHub credentials or SSH private keys reside in Debian. Coding agents and development tools retain native filesystem performance and direct tool execution on Ubuntu. Debian remains a clean, disposable container execution and validation target. Build files can be transferred cleanly via `rsync` or SSH.
3. **Remote-development workspace inside Debian (e.g., VS Code Remote Server / SSHFS):**
   - *Considerations:* Running remote server daemons inside Debian consumes memory and disk resources on the minimal VM. Network filesystems like SSHFS can introduce caching latency and file permission mapping discrepancies with container volumes.

This assessment recommends maintaining source files on Ubuntu and deploying to Debian as a practical development pattern, rather than a subject requirement.

### Docker Engine installation and runtime verification

Docker Engine 29.9.3, Docker Compose 5.7.0, and Buildx 0.38.1 are installed from Docker's official APT repository for Debian and verified active and enabled. The `hello-world` test container ran successfully.

**Reference:** [Install Docker Engine on Debian](https://docs.docker.com/engine/install/debian/)

### Verify prerequisites

```bash
cat /etc/os-release
docker --version
docker compose version
docker buildx version
make --version
```

Expected results:

- Debian 12 is installed.
- Docker Engine 29.9.3 is active and enabled.
- The Compose plugin 5.7.0 is available.
- Buildx 0.38.1 is available.
- GNU Make is installed.

Docker commands require an account authorized to access the Docker daemon. Use `sudo` where necessary.

<details>
<summary><strong>Docker permissions and security</strong></summary>

Docker Engine normally runs with root privileges.

Adding a user to the `docker` group allows Docker commands without `sudo`, but effectively grants root-level control over the host.

For a dedicated development VM, either:

- Use Docker through `sudo`.
- Explicitly configure Docker group access after understanding the privilege implications.

Do not expose the Docker daemon through an unauthenticated TCP endpoint.

**Reference:** [Linux post-installation steps](https://docs.docker.com/engine/install/linux-postinstall/)

</details>

## 2. Repository structure

The project follows this structure:

```text
inception/
├── Makefile
├── README.md
├── USER_DOC.md
├── DEV_DOC.md
├── .gitignore
│
├── docs/
│   ├── ARCHITECTURE.md
│   ├── CONCEPTS.md
│   ├── BUILD_GUIDE.md
│   ├── BONUS.md
│   └── VALIDATION.md
│
├── secrets/
│
└── srcs/
    ├── docker-compose.yml
    ├── .env
    ├── .env.example
    │
    └── requirements/
        ├── mariadb/
        ├── wordpress/
        ├── nginx/
        └── bonus/
            ├── redis/
            ├── ftp/
            ├── showcase/
            ├── adminer/
            └── monitor/
```

The repository includes Dockerfiles, service configuration, and initialization scripts.

The following are created locally and must not be committed:

- `srcs/.env`
- Files inside `secrets/`
- TLS private keys and locally generated certificates
- Temporary runtime and debugging files

> [!IMPORTANT]
> All required service configuration files belong under `srcs/`. The root Makefile controls infrastructure execution.
>
> Persistent WordPress and MariaDB data must remain in Docker named volumes, not inside the repository.

## 3. Prepare Docker storage

The two mandatory named volumes must store their data under:

`/home/paalexan/data`

The selected approach configures Docker Engine's data directory.

### Configure the daemon

Create the intended directory:

```bash
sudo install -d -m 0711 /home/paalexan/data
```

Edit:

`/etc/docker/daemon.json`

Add the following setting, preserving any other required daemon configuration:

```json
{
  "data-root": "/home/paalexan/data"
}
```

Restart the daemon:

```bash
sudo systemctl restart docker
```

Verify:

```bash
docker info --format '{{.DockerRootDir}}'
```

Expected output:

```text
/home/paalexan/data
```

> [!WARNING]
> Configure `data-root` before creating project containers and volumes.
>
> Changing Docker's data directory does not automatically migrate previously stored data. Apply this configuration only to the dedicated VM's Docker daemon.

### Verified named-volume storage

A temporary named volume was created to verify Docker daemon storage behavior:

```bash
docker volume create inception-storage-preflight
docker volume inspect inception-storage-preflight
docker volume rm inception-storage-preflight
```

Its `Mountpoint` was confirmed under `/home/paalexan/data/volumes/inception-storage-preflight/_data`, and the temporary volume was subsequently removed.

With Docker Engine 29+, containerd may store image layers separately. The Inception requirement concerns the location of the mandatory named-volume contents.

**References:**
- [Docker daemon configuration](https://docs.docker.com/engine/daemon/)
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)

## 4. Configure the environment

Obtain the project source and open its root directory.

Confirm that the expected configuration files are present:

```bash
test -f Makefile
test -f srcs/docker-compose.yml
test -f srcs/.env.example
```

### Environment variables

Create the local environment file:

```bash
cp srcs/.env.example srcs/.env
```

Edit `srcs/.env` to match the VM configuration.

The initial configuration contract includes:

| Variable | Purpose |
|---|---|
| `DOMAIN_NAME` | Local WordPress domain |
| `LOGIN` | 42 learner login |
| `MYSQL_DATABASE` | WordPress database name |
| `MYSQL_USER` | WordPress database account |
| `WP_TITLE` | Initial website title |
| `WP_ADMIN_USER` | WordPress administrator username |
| `WP_USER` | Secondary WordPress account |

Additional variables may be needed for FTPS passive networking and optional services.

Example non-sensitive configuration:

```dotenv
DOMAIN_NAME=paalexan.42.fr
LOGIN=paalexan

MYSQL_DATABASE=wordpress
MYSQL_USER=wordpress

WP_TITLE=Inception
WP_ADMIN_USER=operator
WP_USER=paalexan
```

The exact variable names must remain consistent with the implemented Compose file and initialization scripts.

> [!NOTE]
> The `.env` file provides variables for Compose interpolation. It does not automatically pass every variable into every container.
>
> Container environment variables must be explicitly defined through Compose.

### Secrets

Create the local secrets directory:

```bash
mkdir -p secrets
chmod 700 secrets
```

The proposed secret inventory is:

| File | Purpose |
|---|---|
| `db_root_password.txt` | MariaDB root credential |
| `db_password.txt` | WordPress database credential |
| `wp_admin_password.txt` | WordPress administrator credential |
| `wp_user_password.txt` | Secondary WordPress user credential |
| `ftp_password.txt` | FTPS account credential |
| `tls.crt` | Development TLS certificate |
| `tls.key` | Development TLS private key |

Generate independent credentials:

```bash
umask 077

for name in \
    db_root_password \
    db_password \
    wp_admin_password \
    wp_user_password \
    ftp_password
do
    if [ ! -e "secrets/${name}.txt" ]; then
        openssl rand -base64 32 \
            > "secrets/${name}.txt"
    fi
done
```

This avoids overwriting existing password files.

Do not regenerate credentials for an initialized application without understanding how the corresponding account passwords are managed.

### TLS certificate

Generate a development certificate if one has not already been configured:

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

The generated certificate is self-signed. Browsers will not automatically trust it.

The private key must remain excluded from Git.

> [!CAUTION]
> Before running the certificate command, ensure it will not overwrite an existing key and certificate pair.
>
> Store secrets with restrictive permissions and avoid printing their contents into shell history or logs.

<details>
<summary><strong>How Docker Compose secrets work</strong></summary>

Compose defines secrets and grants them to selected services.

Authorized containers receive the secrets as files, normally beneath:

```text
/run/secrets/
```

For example, a database initialization script may read:

```text
/run/secrets/db_password
```

File-backed Compose secrets do not automatically become environment variables.

Applications must explicitly read the files or receive the values through a secure initialization mechanism.

**Reference:** [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)

</details>

### Verify Git exclusions

```bash
git check-ignore -v srcs/.env
git check-ignore -v secrets/db_password.txt
git status --short
```

Expected result: Local configuration containing secrets is ignored.

Never commit credentials, private keys, or passwords.

## 5. Build and launch

The root Makefile is the primary project interface.

### Makefile targets

| Command | Function | Status |
|---|---|---|
| `make` / `make all` / `make up` | Build and start mandatory services | Implemented (M1) |
| `make build` | Build mandatory container images | Implemented (M1) |
| `make restart` | Restart service containers without deleting volumes | Implemented (M1) |
| `make stop` | Stop running containers without removing them | Implemented (M1) |
| `make start` | Start stopped containers | Implemented (M1) |
| `make down` | Stop project containers while preserving named volumes | Implemented (M1) |
| `make status` | Display service status | Implemented (M1) |
| `make logs` | Inspect service logs | Implemented (M1) |
| `make clean` | Non-destructive cleanup of containers and networks | Implemented (M1) |
| `make re` | Clean containers and rebuild/restart stack (preserves volumes) | Implemented (M1) |
| `make fclean` | Destructive cleanup requiring `CONFIRM_VOLUME_DELETION=yes` | Implemented (M1) |
| `make sync` | Safely synchronize allowlisted source files from Ubuntu to Debian | Implemented (M1) |
| `make bonus` | Enable general bonus services | Future (Milestone M5) |
| `make adminer` | Enable Adminer on demand | Future (Milestone M5) |

> [!IMPORTANT]
> **Host boundary safeguard:** Runtime Makefile targets (`all`, `up`, `build`, `down`, `restart`, `clean`, `fclean`, `re`) enforce that they execute only inside the Debian virtual machine (`inception`). If invoked on Ubuntu, they fail safely before contacting any Docker daemon.
>
> `make sync` is executed on Ubuntu to deploy allowlisted project source files to Debian.
>
> On Debian, because `sudo` requires password authentication and the user is not in the `docker` group, run `sudo make <target>` or `make <target> SUDO=sudo`.

### Mandatory stack

```bash
make up
```

Expected mandatory services:

```text
nginx
wordpress
mariadb
```

`make all` serves as an alias to build and start the mandatory services defined by subject v5.4. Optional bonus services belong to Milestone M5.

### Optional services

```bash
make bonus
make adminer
```

Adminer is intended to run only when explicitly enabled.

> [!IMPORTANT]
> Starting the mandatory stack must not require Redis, FTP, Adminer, Monit, or the showcase.
>
> Disabled bonus containers must not prevent NGINX or WordPress from starting.

## 6. Direct Docker Compose operations

The Makefile wraps Docker Compose. Direct Compose commands remain useful for development and diagnosis.

All examples below assume the repository root is the current working directory.

### Shared Compose command

Define this shell helper:

```bash
dc() {
    docker compose \
        --env-file srcs/.env \
        -f srcs/docker-compose.yml \
        "$@"
}
```

The helper exists only in the current shell session.

### Validate configuration

Mandatory configuration:

```bash
dc config --quiet
```

Full configuration:

```bash
dc --profile bonus --profile adminer config --quiet
```

A successful result means Compose accepted the configuration. It does not prove the containers will build or run correctly.

### Build images

```bash
dc build
```

Build the complete stack:

```bash
dc --profile bonus --profile adminer build
```

### Start services

Mandatory:

```bash
dc up -d --build
```

General bonuses:

```bash
dc --profile bonus up -d --build
```

Complete stack:

```bash
dc --profile bonus --profile adminer up -d --build
```

### Inspect status

```bash
dc ps
dc --profile bonus --profile adminer ps
```

### View logs

```bash
dc logs --tail=100
dc logs --tail=100 wordpress
dc logs --tail=100 mariadb
```

Follow logs in real time:

```bash
dc logs -f nginx
```

### Execute commands inside containers

Open a shell:

```bash
dc exec wordpress sh
```

Inspect WordPress accounts:

```bash
dc exec -T -u www-data wordpress \
    wp user list \
    --fields=user_login,roles \
    --path=/var/www/html
```

The WordPress path and execution user must match the final implementation.

### Stop services

Stop the mandatory stack:

```bash
dc stop
```

Stop the complete active stack:

```bash
dc --profile bonus --profile adminer stop
```

To stop and remove the complete stack's containers and networks while preserving named volumes:

```bash
dc --profile bonus --profile adminer down
```

> [!WARNING]
> Activating profiles does not automatically deactivate containers started under different profiles.
>
> Use the intended complete-profile shutdown operation when returning to mandatory-only testing.

<details>
<summary><strong>Docker Compose shutdown vs data deletion</strong></summary>

| Operation | Effect |
|---|---|
| `docker compose stop` | Stops containers without removing them |
| `docker compose down` | Removes project containers and networks, normally retaining named volumes |
| `docker compose down -v` | Also removes applicable named volumes |
| `docker volume prune` | Removes unused volumes, potentially including valuable data |

Never use `down -v` or volume pruning as part of an ordinary restart or cleanup procedure.

**Reference:** [Docker Compose down](https://docs.docker.com/reference/cli/docker/compose/down/)

</details>

## 7. Networking and domain resolution

The infrastructure uses two Docker networks.

| Network | Purpose |
|---|---|
| `app_net` | NGINX and application communication |
| `data_net` | Internal MariaDB and Redis communication |

The data network is configured as internal.

Docker containers communicate using service names, such as:

```text
wordpress:9000
mariadb:3306
redis:6379
```

These addresses are used inside the appropriate Docker networks.

### Published ports

| Service | Exposure |
|---|---|
| NGINX | HTTPS 443 |
| WordPress | Internal FastCGI 9000 |
| MariaDB | Internal TCP 3306 |
| Redis | Internal TCP 6379 |
| FTPS | Control port 21 and configured passive range |
| Showcase | Internal HTTP |
| Adminer | Internal FastCGI |
| Monit | Internal monitoring access |

Only NGINX publishes an HTTP(S) port.

FTPS uses additional ports when enabled, as allowed for bonus services.

### Local DNS configuration

The client must resolve:

`paalexan.42.fr`

to the VM's reachable IP address.

On Linux, a local `/etc/hosts` entry can provide this resolution.

Conceptually:

```text
<VM_IP> paalexan.42.fr
```

Replace `<VM_IP>` with the actual reachable VM address.

Verify the mapping:

```bash
getent hosts paalexan.42.fr
```

The address must match the intended VM networking configuration.

### Verify HTTPS

```bash
curl -k -I https://paalexan.42.fr/
```

The `-k` option is appropriate only for diagnosing a development certificate that is not trusted by the client.

For normal trusted HTTPS access, certificate verification must remain enabled.

<details>
<summary><strong>VirtualBox networking considerations</strong></summary>

**NAT:** Provides outbound network connectivity, but incoming traffic may require explicit port forwarding.

**Bridged:** Allows the VM to participate directly on a network when permitted by the network environment.

**Host-only:** Provides communication between the host and VM, but normally requires additional configuration for internet access.

For FTPS, passive data ports must be reachable by the client through both Docker's published ports and any VM-level network forwarding.

**Reference:** [VirtualBox networking](https://www.virtualbox.org/manual/ch06.html)

</details>

## 8. Persistent data and volumes

The mandatory infrastructure has two Docker named volumes.

| Volume | Purpose | Access |
|---|---|---|
| `mariadb_data` | Database files | MariaDB read/write |
| `wordpress_data` | WordPress files | WordPress read/write, NGINX read-only |

When FTP is enabled, it receives restricted access to the WordPress volume.

### Inspect volumes

```bash
docker volume ls
```

Inspect the mounts of the running database container:

```bash
docker inspect \
    --format '{{json .Mounts}}' \
    "$(dc ps -q mariadb)"
```

Inspect the WordPress container:

```bash
docker inspect \
    --format '{{json .Mounts}}' \
    "$(dc ps -q wordpress)"
```

Determine the actual volume names from the mount information.

Then inspect each volume:

```bash
docker volume inspect <VOLUME_NAME>
```

Expected results:

- Driver: `local`.
- Container mount type: `volume`.
- Volume data stored beneath `/home/paalexan/data`.
- No bind-backed local volume configuration for mandatory storage.

Docker Compose may add a project prefix to the volume names.

### Persistence behavior

Named volumes survive ordinary container removal and recreation.

To test persistence:

1. Create a WordPress post.
2. Upload a media file.
3. Stop the stack without removing volumes.
4. Restart it.
5. Verify the post and media still exist.
6. Recreate the containers.
7. Repeat verification.

### Backup considerations

Named volumes provide persistence, not an independent backup.

The selected custom bonus is infrastructure monitoring, not automated backups.

Before performing destructive maintenance, create recoverable copies of:

- The MariaDB database.
- The WordPress website files.
- Necessary local configuration and credentials.

Database backups should use a consistent database-aware export or backup mechanism. Copying live database files without coordinating with MariaDB may produce an unusable backup.

> [!CAUTION]
> A backup stored only on the same VM does not protect against loss of that VM.
>
> Restore procedures must be tested separately from the ability to create archives.

**References:**
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [MariaDB backup and restore](https://mariadb.com/docs/server/server-usage/backing-up-and-restoring-databases/)

## 9. Service initialization

MariaDB and WordPress require first-run initialization.

### MariaDB

On first startup:

1. Initialize the database files.
2. Configure the root database account.
3. Create the WordPress database.
4. Create the application database account.
5. Apply the required privileges.

On subsequent startups, preserve the existing database and accounts.

### WordPress

WP-CLI performs application initialization.

The required procedure is:

1. Wait for MariaDB readiness.
2. Prepare the WordPress configuration.
3. Check whether WordPress is already installed.
4. Perform first-run installation when necessary.
5. Create the required administrator account.
6. Create the second WordPress account.
7. Start PHP-FPM in the foreground.

The administrator username must not contain `admin` or `administrator`, regardless of capitalization.

> [!IMPORTANT]
> Initialization must be idempotent.
>
> Restarting a container must not reset the database, overwrite passwords, duplicate users, or remove content.

**References:**
- [WP-CLI commands](https://developer.wordpress.org/cli/commands/)
- [Docker Compose startup order](https://docs.docker.com/compose/how-tos/startup-order/)

### Service readiness contract (M2 and M3 coordination proposal)

In Milestone M1, Docker Compose specifies short-form `depends_on: [mariadb]` under WordPress. This enforces only container startup order (Docker starts the MariaDB container before WordPress), but provides **no guarantee** that the database daemon inside is initialized, listening on TCP 3306, or ready to accept SQL connections. M1 explicitly makes no claim of runtime readiness guarantees.

The readiness contract for Milestones M2 and M3 is defined as follows:

1. **MariaDB Health Check (Milestone M2 responsibility):**
   When implementing MariaDB, M2 will define a container health check in `srcs/docker-compose.yml`:
   ```yaml
   healthcheck:
     test: ["CMD-SHELL", "mariadb-admin ping -h localhost --silent"]
     interval: 3s
     timeout: 3s
     retries: 10
     start_period: 10s
   ```
   The MariaDB entrypoint script (`srcs/requirements/mariadb/tools/entrypoint.sh`) must initialize system tables and grant database user permissions before MariaDB transitions to accepting application queries.

2. **WordPress Startup Retry and Dependency Condition (Milestone M3 responsibility):**
   When implementing WordPress, M3 will update `srcs/docker-compose.yml` to use condition-aware dependencies:
   ```yaml
   depends_on:
     mariadb:
       condition: service_healthy
   ```
   Additionally, the WordPress entrypoint script (`srcs/requirements/wordpress/tools/entrypoint.sh`) will implement application-level retry handling (e.g., looping with a short sleep and timeout until database connectivity succeeds) before executing WP-CLI commands (`wp core is-installed`, `wp config create`, `wp core install`).

This dual-layer readiness contract ensures reliable startup regardless of VM resource constraints without introducing premature changes in M1.

## 10. Common development operations

| Task | Command |
|---|---|
| Build and start mandatory services | `make up` |
| Start the complete stack | `make all` |
| View project status | `make status` |
| Inspect project logs | `make logs` |
| Stop project services | `make down` |
| Validate Compose | `dc config --quiet` |
| View container details | `docker inspect <container>` |
| View volumes | `docker volume ls` |
| View networks | `docker network ls` |
| Inspect container processes | `dc top` |

The Make targets shown are the planned project interface. Their implementations must be checked against the final Makefile.

### When modifying a Dockerfile

After editing a Dockerfile:

1. Rebuild the affected image.
2. Recreate the affected service when required.
3. Check the service logs and health.
4. Repeat its relevant validation tests.

For example:

```bash
dc up -d --build wordpress
```

This targets the WordPress service and its necessary dependencies according to Compose configuration.

### When modifying a configuration file

Determine whether the file is:

- Embedded in the image during build.
- Mounted into the container.
- Generated by an entrypoint.
- Stored in a persistent volume.

This determines whether a rebuild, restart, or container recreation is necessary.

Do not assume restarting a container will apply every source-file change.

### When changing credentials

Changing a secret file does not automatically change an existing MariaDB or WordPress account password.

Credential rotation requires updating the underlying account and coordinating the services that use it.

Do not overwrite an initialized application's secret files without planning the corresponding account updates.

## 11. Troubleshooting

| Problem | Check |
|---|---|
| Docker unavailable | Docker daemon status and logs |
| Compose configuration invalid | `dc config --quiet` |
| Container exits | Service logs and entrypoint |
| MariaDB connection fails | Database readiness, credentials, data network |
| WordPress setup fails | WP-CLI, database privileges, filesystem permissions |
| NGINX returns 502 | PHP-FPM status and FastCGI configuration |
| HTTPS unavailable | VM networking, DNS, port 443 |
| TLS warning | Certificate trust and hostname |
| Content disappears | Named-volume mounts and initialization logic |
| Redis breaks WordPress | Object-cache integration and fallback |
| FTPS transfers fail | Passive-mode address, ports, NAT |
| Showcase files fail | `/showcase/` routing and asset paths |
| Adminer unavailable | Profile activation and FastCGI configuration |
| Monit reports false failures | Active profiles and monitoring checks |

### Recommended diagnostic sequence

1. Confirm Docker Engine is running.
2. Validate the Compose configuration.
3. Inspect container status.
4. Read the failing service logs.
5. Inspect network connectivity.
6. Verify secrets and file permissions.
7. Check dependent services.
8. Correct the smallest confirmed issue.
9. Repeat the affected validation tests.

Avoid deleting volumes or rebuilding unrelated services during diagnosis.

<details>
<summary><strong>Useful diagnostic commands</strong></summary>

Inspect Docker:

```bash
sudo systemctl status docker
sudo journalctl -u docker --no-pager -n 100
```

Inspect project containers:

```bash
dc ps
dc logs --tail=100
```

Inspect a service:

```bash
dc logs --tail=100 wordpress
dc top wordpress
```

Inspect networks:

```bash
docker network ls
```

Inspect mounted volumes:

```bash
docker volume ls
docker volume inspect <VOLUME_NAME>
```

**Reference:** [Docker CLI documentation](https://docs.docker.com/reference/cli/docker/)

</details>

## 12. Clean environment verification

The infrastructure must be reproducible using the repository and documented configuration.

A clean environment should require only:

1. A compatible Debian 12 VM.
2. Docker Engine and the Compose plugin.
3. GNU Make and basic administration utilities.
4. Repository source files.
5. Locally generated `.env` configuration.
6. Locally generated secrets and TLS certificates.
7. The documented Docker storage configuration.

No previously built images, container filesystems, or existing database volumes may be assumed.

### Acceptance criteria

- [x] The mandatory infrastructure builds from source.
- [x] Docker Compose validates without errors.
- [x] All three mandatory containers start.
- [x] WordPress is accessible over HTTPS.
- [x] Both required WordPress users exist.
- [x] MariaDB and WordPress use persistent named volumes.
- [x] The named-volume data resides under the required host directory (/home/paalexan/data).
- [x] No sensitive credentials are committed.
- [x] All five bonus services can be enabled.
- [ ] Disabling every bonus independently does not disrupt mandatory operation (not exhaustively tested).
- [ ] The complete [VALIDATION.md](docs/VALIDATION.md) checklist has been executed (remaining manual checks pending).

## References

### Project documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Core concepts](docs/CONCEPTS.md)
- [Build guide](docs/BUILD_GUIDE.md)
- [Bonus services](docs/BONUS.md)
- [Validation procedures](docs/VALIDATION.md)
- [User documentation](USER_DOC.md)

### Official references

- [Debian documentation](https://www.debian.org/doc/)
- [Docker Engine installation](https://docs.docker.com/engine/install/debian/)
- [Docker daemon configuration](https://docs.docker.com/engine/daemon/)
- [Docker Compose documentation](https://docs.docker.com/compose/)
- [Compose environment variables](https://docs.docker.com/compose/how-tos/environment-variables/)
- [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)
- [Docker networking](https://docs.docker.com/engine/network/)
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [NGINX documentation](https://nginx.org/en/docs/)
- [WP-CLI documentation](https://developer.wordpress.org/cli/commands/)
- [MariaDB documentation](https://mariadb.com/docs/server/)
