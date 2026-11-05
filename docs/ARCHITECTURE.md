# Architecture

> [!IMPORTANT]
> **Status: Design specification**
>
> This document describes the intended architecture of the 42 Inception project, based on subject version 5.4.
>
> The mandatory infrastructure must remain fully functional without any bonus services.

## Overview

Inception is a system administration project that uses Docker to deploy a multi-service infrastructure inside a Linux virtual machine.

The infrastructure hosts a WordPress website backed by MariaDB, served through NGINX over HTTPS. Optional services extend the stack with caching, secure file transfer, database administration, static hosting, and infrastructure monitoring.

### Design principles

- **Isolation:** Each service runs in its own dedicated container.
- **Reproducibility:** The infrastructure can be rebuilt from repository files.
- **Persistence:** Application data survives container recreation.
- **Security:** Internal services remain isolated, with controlled external access.
- **Modularity:** Bonus services can be enabled without modifying the mandatory stack.
- **Simplicity:** Prefer standard tools and explicit configuration over unnecessary abstractions.

## System architecture

```mermaid
flowchart TB
    Browser["Browser"]
    FTPClient["FTPS Client"]

    subgraph VM["Debian 12 Virtual Machine"]
        NGINX["NGINX<br/>TLS / HTTPS"]
        WP["WordPress<br/>PHP-FPM"]
        DB["MariaDB"]
        Redis["Redis Cache"]
        FTP["vsftpd / FTPS"]
        Static["Developer Portfolio"]
        Adminer["Adminer / PHP-FPM"]
        Monit["Monit"]

        WPVolume[("WordPress Volume")]
        DBVolume[("MariaDB Volume")]
    end

    Browser -->|"HTTPS :443"| NGINX
    FTPClient -.->|"FTPS + passive ports"| FTP

    NGINX -->|"FastCGI :9000"| WP
    NGINX -.->|"HTTP"| Static
    NGINX -.->|"FastCGI"| Adminer

    WP -->|"SQL :3306"| DB
    WP -.->|"Object Cache :6379"| Redis
    Adminer -.->|"SQL"| DB

    NGINX -->|"Read-only"| WPVolume
    WP -->|"Read / Write"| WPVolume
    FTP -.->|"Read / Write"| WPVolume
    DB -->|"Read / Write"| DBVolume

    Monit -.->|"Health Checks"| WP
    Monit -.->|"Health Checks"| DB
    Monit -.->|"Health Checks"| Redis

    classDef mandatory fill:#dbeafe,stroke:#2563eb,color:#1e3a8a
    classDef bonus fill:#f3e8ff,stroke:#9333ea,color:#581c87
    classDef storage fill:#dcfce7,stroke:#16a34a,color:#14532d

    class NGINX,WP,DB mandatory
    class Redis,FTP,Static,Adminer,Monit bonus
    class WPVolume,DBVolume storage
```

**Legend:**

- Blue: Mandatory services.
- Purple: Bonus services.
- Green: Persistent named volumes.
- Solid connections: Mandatory functionality.
- Dashed connections: Optional functionality.

> [!NOTE]
> The diagram shows logical communication and storage dependencies, not physical network membership. The Docker networks are defined separately below. Monitoring connections are illustrative rather than exhaustive.

## Infrastructure components

### Mandatory services

| Service | Technology | Responsibility |
|---|---|---|
| NGINX | NGINX | HTTPS entry point, TLS termination, request routing |
| WordPress | WordPress + PHP-FPM | Dynamic Inception infrastructure presentation |
| MariaDB | MariaDB | Relational database and persistent application data |

Every service uses a custom Dockerfile built from Debian 12 (Bookworm). Prebuilt application images are not permitted.

### Bonus services

| Service | Technology | Responsibility |
|---|---|---|
| Redis | Redis | WordPress object caching |
| FTP | vsftpd | Encrypted file transfers to WordPress storage |
| Static website | HTML, CSS, JavaScript + Lighttpd | Independent developer portfolio |
| Adminer | Adminer + PHP-FPM | Database administration |
| Monitoring | Monit | Service availability and health monitoring |

The monitoring container fulfills the custom-service bonus requirement.

<details>
<summary><strong>Why use separate containers?</strong></summary>

A container should have a clear responsibility and lifecycle.

Separating services allows them to be:

- Configured and restarted independently.
- Updated without rebuilding unrelated services.
- Connected only to the networks they require.
- Diagnosed through dedicated logs and health checks.

Docker containers share the host kernel but isolate processes and filesystems using Linux kernel features.

**References:**
- [Docker: What is a container?](https://www.docker.com/resources/what-container/)
- [Docker Engine overview](https://docs.docker.com/engine/)

</details>

## Virtualization and container images

The complete infrastructure runs inside a Debian 12 virtual machine.

```text
Physical Machine
└── Virtualization Platform
    └── Debian 12 VM
        └── Docker Engine
            └── Docker Compose
                ├── Mandatory Containers
                └── Optional Bonus Containers
```

| Component | Selection |
|---|---|
| Virtualization | VirtualBox |
| Guest operating system | Debian 12 (Bookworm) |
| Container base image | Debian 12 (Bookworm) |
| Container engine | Docker Engine |
| Orchestration | Docker Compose |
| Automation | GNU Make |

The virtualization platform is not part of the application contract. The project must be reproducible from its source files on a newly provisioned compatible Linux VM.

Container images will use explicit base-image tags rather than `latest`.

> [!NOTE]
> Debian 12 is the previous stable Debian release as of November 2026. Its selection satisfies the subject's base-image requirement at the time of this design. The base-image rule must be rechecked if the project is evaluated after a future Debian stable release.

<details>
<summary><strong>Virtual machines vs containers</strong></summary>

| Virtual Machine | Docker Container |
|---|---|
| Virtualizes hardware | Isolates operating-system processes |
| Runs its own guest kernel | Shares the host kernel |
| Requires a guest operating system | Uses an image with application dependencies |
| Generally has greater resource overhead | Generally has lower resource overhead |

Inception combines both technologies: a VM provides the required execution environment, while Docker isolates individual application services.

**References:**
- [Docker: Containers and virtual machines](https://www.docker.com/resources/what-container/)
- [Red Hat: VMs vs containers](https://www.redhat.com/en/topics/containers/containers-vs-vms)

</details>

## Networking

The infrastructure uses two user-defined Docker bridge networks.

| Network | Purpose | External connectivity |
|---|---|---|
| `app_net` | Application communication and HTTPS routing | Through published service ports |
| `data_net` | Database and cache communication | Internal Docker network |

The `data_net` network uses Docker's `internal` network setting to prevent direct external connectivity.

### Network membership

| Service | `app_net` | `data_net` |
|---|:---:|:---:|
| NGINX | Yes | No |
| WordPress | Yes | Yes |
| MariaDB | No | Yes |
| Redis | No | Yes |
| FTP | Yes | No |
| Static website | Yes | No |
| Adminer | Yes | Yes |
| Monit | Yes | Yes |

This provides network separation without requiring additional proxy containers.

Services communicate using Docker's internal DNS and Compose service names rather than hardcoded container IP addresses.

> [!IMPORTANT]
> WordPress and Adminer are permitted to access the data network. NGINX must not connect directly to MariaDB or Redis.

<details>
<summary><strong>Why not use host networking?</strong></summary>

Docker bridge networks provide their own network namespaces, addressing, and service discovery.

Host networking removes this network isolation by sharing the host network namespace.

Bridge networks offer:

- Service-to-service communication by name.
- Explicit port publishing.
- Better separation between application and database services.
- Isolation from unrelated host services.

Host networking and legacy Docker links are forbidden by the Inception subject.

**References:**
- [Docker bridge networks](https://docs.docker.com/engine/network/drivers/bridge/)
- [Docker network drivers](https://docs.docker.com/engine/network/drivers/)

</details>

## HTTPS and request routing

NGINX is the only HTTP(S) entry point.

The mandatory website uses:

`https://paalexan.42.fr`

The domain must resolve to the VM's reachable IP address. This can be configured using local name resolution, without requiring a public DNS record.

### Routing contract

| Path | Destination | Availability |
|---|---|---|
| `/` | WordPress | Mandatory |
| `/wp-admin/` | WordPress administration | Mandatory |
| `/showcase/` | Static website | Bonus |
| `/adminer/` | Adminer | On demand |

The monitoring dashboard is not included in the public routing contract. CLI-based monitoring is the default; web access may be added if it can be secured and routed correctly.

### TLS configuration

- Accept TLS 1.2 and TLS 1.3 only.
- Publish HTTPS on port 443.
- Use a locally generated TLS certificate.
- Keep private keys outside Git.
- Do not publish HTTP port 80.
- Forward PHP requests to WordPress through FastCGI.

NGINX handles TLS termination. The WordPress container does not run its own web server.

> [!WARNING]
> Optional routes must not prevent NGINX from starting when bonus containers are disabled.
>
> The final configuration must handle unavailable optional upstreams without failing mandatory startup.

<details>
<summary><strong>HTTPS, FastCGI, and reverse proxying</strong></summary>

**HTTPS** encrypts communication between the browser and NGINX using TLS.

**FastCGI** connects NGINX to the PHP-FPM application runtime. PHP-FPM executes PHP scripts and returns their results.

**HTTP reverse proxying** forwards requests from NGINX to independent HTTP services, such as the static showcase.

WordPress must remain aware of the original HTTPS request so that generated URLs and administration redirects use the correct scheme.

**References:**
- [NGINX FastCGI module](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html)
- [NGINX proxy module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html)
- [Mozilla TLS configuration guidelines](https://wiki.mozilla.org/Security/Server_Side_TLS)

</details>

## Persistent storage

The infrastructure uses two mandatory Docker named volumes.

| Volume | Consumer | Contents |
|---|---|---|
| `mariadb_data` | MariaDB | Database files |
| `wordpress_data` | WordPress, NGINX, FTP | WordPress application files and uploads |

Volume access follows the principle of least privilege:

- MariaDB requires read/write access to its database volume.
- WordPress requires read/write access to its website volume.
- NGINX requires read-only access to the website files.
- FTP requires restricted read/write access to the website volume.

### Host storage location

The Inception subject requires the persistent data to reside under:

`/home/paalexan/data`

The proposed implementation configures Docker Engine's `data-root` to this directory.

```json
{
  "data-root": "/home/paalexan/data"
}
```

This configuration applies to the Docker daemon running inside the dedicated VM.

Ordinary Docker local named volumes will reside below the configured Docker data directory. Their actual mountpoints must be verified with `docker volume inspect`.

> [!IMPORTANT]
> The two mandatory data volumes must remain Docker named volumes. Bind mounts and bind-backed local volume configurations are not permitted for these stores.
>
> Docker's `data-root` is a VM-level configuration, not a Compose volume declaration. It must be configured during VM provisioning.

<details>
<summary><strong>Named volumes, bind mounts, and Docker data-root</strong></summary>

**Named volume:** Persistent storage managed by Docker independently from the container lifecycle.

**Bind mount:** Maps an explicitly selected host filesystem path into a container.

**Docker data-root:** Specifies where the Docker daemon stores its managed data, including ordinary local volumes.

The design uses Docker's native volume management rather than mapping host directories directly into containers.

With Docker Engine 29+, containerd may store image layers separately. This does not change the named-volume requirement.

**References:**
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [Docker daemon configuration](https://docs.docker.com/engine/daemon/)
- [Docker containerd image store](https://docs.docker.com/engine/storage/containerd/)

</details>

## Configuration and secrets

Configuration and credentials are handled separately.

| Mechanism | Intended contents | Git |
|---|---|---|
| `srcs/.env` | Domain, database name, usernames, paths, non-sensitive settings | Ignored |
| `srcs/.env.example` | Safe configuration examples | Tracked |
| `secrets/` | Passwords, private keys, sensitive credentials | Ignored |
| Docker Compose secrets | Restricted delivery of credentials to containers | Defined in Compose |

Sensitive values are not embedded in Dockerfiles, images, committed scripts, or documentation examples.

Docker Compose secrets expose authorized secret files under `/run/secrets/` within containers.

Applications and initialization scripts must explicitly read these files where necessary.

> [!CAUTION]
> Docker Compose file-backed secrets are delivered through individual file mounts. These are distinct from the forbidden bind mounts for WordPress and MariaDB persistent storage.
>
> Permissions and secret visibility must still be checked.

**Reference:** [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)

## Application initialization

Initialization must be reproducible and safe to execute more than once.

### MariaDB

The initialization process must:

1. Create the WordPress database if necessary.
2. Configure the intended database accounts.
3. Grant only required privileges to the application account.
4. Preserve existing database contents on subsequent starts.
5. Avoid exposing the database through a published host port.

### WordPress

WordPress initialization uses WP-CLI.

The initialization process must:

1. Wait for MariaDB readiness.
2. Install or configure WordPress when no installation exists.
3. Create the required administrator account.
4. Create a second, non-administrator WordPress account.
5. Preserve existing installation data and accounts.
6. Avoid repeating first-run operations after a restart.

The administrator username must not contain `admin` or `administrator`, regardless of capitalization.

WordPress application accounts are distinct from MariaDB database accounts.

> [!NOTE]
> Initialization is idempotent when repeated execution does not corrupt, reset, or unnecessarily duplicate existing state.
>
> Existing credentials must not be silently replaced during normal startup.

**Reference:** [WP-CLI documentation](https://developer.wordpress.org/cli/commands/)

## Bonus service architecture

Bonus containers are independent extensions of the mandatory stack.

<details>
<summary><strong>Redis: WordPress object caching</strong></summary>

Redis provides in-memory object caching for WordPress.

**Design:**

- Run Redis in its own container.
- Connect Redis only to `data_net`.
- Do not publish port 6379.
- Integrate Redis using a compatible WordPress object-cache plugin.
- Treat cached content as disposable data.

WordPress must remain functional when Redis is disabled or unavailable.

A persistent Redis volume is not required for this use case.

**Reference:** [Redis Object Cache for WordPress](https://wordpress.org/plugins/redis-cache/)

</details>

<details>
<summary><strong>FTP: Secure WordPress file transfer</strong></summary>

The FTP bonus uses `vsftpd` with explicit FTPS.

**Design:**

- Dedicated FTP container.
- Dedicated, restricted FTP account.
- Shared access to the WordPress named volume.
- TLS-protected credentials and transfers.
- Configurable passive-mode address and port range.

The subject permits additional published ports for bonus services.

FTP must not provide unrestricted access to the container filesystem or to MariaDB storage.

**Reference:** [vsftpd project](https://security.appspot.com/vsftpd.html)

</details>

<details>
<summary><strong>Static website: Developer portfolio</strong></summary>

The static website is an independent application built using:

- HTML
- CSS
- JavaScript
- Lighttpd

Its purpose is to showcase software engineering projects, technologies, and relevant professional information independently of WordPress.

The service:

- Does not require PHP.
- Does not connect to MariaDB.
- Does not require a persistent data volume.
- Is served through NGINX under `/showcase/`.

Static assets are packaged into the service image.

**Reference:** [Lighttpd documentation](https://redmine.lighttpd.net/projects/lighttpd/wiki)

</details>

<details>
<summary><strong>Adminer: On-demand database administration</strong></summary>

Adminer provides a browser-based database administration interface.

**Design:**

- Dedicated container with Adminer and PHP-FPM.
- Connected to `app_net` and `data_net`.
- Accessible through NGINX under `/adminer/`.
- Protected by additional HTTP authentication.
- Disabled by default using a dedicated Compose profile.

Adminer must not expose a database port directly to the host.

For routine usage, database access must use a suitably restricted account rather than defaulting to the MariaDB root account.

**Reference:** [Adminer documentation](https://www.adminer.org/en/)

</details>

<details>
<summary><strong>Monit: Infrastructure monitoring</strong></summary>

Monit is the selected custom bonus service.

It monitors infrastructure availability using application-level checks and network probes.

**Monitoring targets:**

| Target | Intended check |
|---|---|
| NGINX | HTTPS response |
| WordPress | Application response |
| MariaDB | Database connectivity |
| Redis | Cache connectivity when enabled |
| FTP | Control-port availability when enabled |
| Static showcase | HTTP response when enabled |
| Adminer | Application availability when enabled |

**Design:**

- Dedicated monitoring container.
- Connected to both application and data networks.
- No privileged container access.
- No Docker socket mount.
- Passive checks of other containers.
- No direct process management of other services.

The monitoring process must run in the foreground.

Inactive bonus services must not be reported as unexpected failures.

**Reference:** [Monit documentation](https://mmonit.com/monit/documentation/monit.html)

</details>

## Lifecycle and orchestration

Docker Compose defines the services, networks, named volumes, health checks, restart policies, and optional profiles.

The root Makefile provides the primary command interface.

### Proposed Makefile interface

| Target | Responsibility | Status |
|---|---|---|
| `make` / `make all` / `make up` | Build and start mandatory services | Implemented (M1) |
| `make build` | Build mandatory container images | Implemented (M1) |
| `make down` | Stop and remove project containers without deleting data | Implemented (M1) |
| `make restart` | Restart service containers without deleting data | Implemented (M1) |
| `make re` | Rebuild and restart stack while preserving data | Implemented (M1) |
| `make clean` | Non-destructive cleanup of containers and networks | Implemented (M1) |
| `make fclean` | Destructive cleanup requiring `CONFIRM_VOLUME_DELETION=yes` | Implemented (M1) |
| `make status` | Display container and service status | Implemented (M1) |
| `make logs` | Inspect container logs | Implemented (M1) |
| `make sync` | Safely synchronize allowlisted files from Ubuntu to Debian | Implemented (M1) |
| `make bonus` | Start mandatory services and general bonuses | Future (Milestone M5) |
| `make adminer` | Enable Adminer on demand | Future (Milestone M5) |

Runtime commands enforce execution inside the Debian VM (`inception`). Ordinary cleanup and rebuild operations (`make clean`, `make re`, `make down`) strictly preserve named volumes. Destructive operations involving persistent volumes are isolated to `make fclean CONFIRM_VOLUME_DELETION=yes`.

### Compose profiles

| Profile | Services |
|---|---|
| Default | NGINX, WordPress, MariaDB |
| `bonus` | Redis, FTP, static showcase, Monit |
| `adminer` | Adminer |

All eight services can be activated together.

The default configuration must not depend on inactive bonus services.

> [!IMPORTANT]
> The mandatory stack must start, operate, and pass validation with no bonus profiles enabled.

**Reference:** [Docker Compose profiles](https://docs.docker.com/compose/how-tos/profiles/)

## Processes, health, and recovery

Containers must execute their primary service as a foreground process.

Startup scripts may prepare configuration and initialize services, but they must eventually execute the actual service process.

Prohibited keep-alive mechanisms include:

- `tail -f`
- `sleep infinity`
- Infinite shell loops used only to keep a container alive.

### Runtime responsibilities

| Mechanism | Responsibility |
|---|---|
| Foreground service process | Maintains the container lifecycle |
| Restart policy | Restarts containers after eligible failures |
| Health check | Reports whether a service is functioning |
| Compose dependency conditions | Coordinates initial startup readiness |
| Monit | Provides optional infrastructure availability checks |

A healthy container is not necessarily proof of complete application correctness. The stack must also pass end-to-end checks.

<details>
<summary><strong>PID 1 and container lifecycle</strong></summary>

PID 1 is the first process inside a container's process namespace.

It has special responsibilities involving signals and child-process cleanup.

A service should receive termination signals correctly and stop cleanly.

Startup scripts should avoid becoming unnecessary long-running wrappers. Where appropriate, they should replace themselves with the primary service using `exec`.

**References:**
- [Dockerfile best practices](https://docs.docker.com/build/building/best-practices/)
- [Docker Compose health checks and dependencies](https://docs.docker.com/compose/how-tos/startup-order/)

</details>

## Security boundaries

The architecture follows these requirements:

- Only NGINX publishes HTTPS port 443 for the mandatory infrastructure.
- Additional FTPS ports are enabled only for the FTP bonus.
- MariaDB and Redis have no published host ports.
- Docker host networking and legacy links are prohibited.
- Sensitive credentials remain outside Git.
- TLS private keys are never embedded in images.
- Runtime services receive only the secrets they require.
- WordPress administration and database administration use separate authentication.
- Container filesystem and network privileges are minimized.
- Monitoring has no access to the Docker control socket.
- Persistent data is retained independently from container lifecycles.

The design prioritizes educational correctness and local deployment. It is not presented as a fully hardened public production hosting platform.

## Validation contract

The architecture is considered successfully implemented only after the following conditions are verified.

- [ ] All images are built from permitted Debian 12 base images.
- [ ] Each service runs in a dedicated container with a corresponding custom Dockerfile.
- [ ] The mandatory stack starts without bonus services.
- [ ] `https://paalexan.42.fr` serves WordPress through TLS 1.2 or 1.3.
- [ ] NGINX is the only published HTTP(S) entry point.
- [ ] MariaDB and Redis cannot be reached directly through published host ports.
- [ ] WordPress contains the required administrator and non-administrator accounts.
- [ ] Both mandatory persistent stores are Docker named volumes under the required host directory.
- [ ] WordPress and MariaDB data survive container recreation.
- [ ] Credentials are excluded from Git and provided safely at runtime.
- [ ] Containers use real foreground service processes and appropriate restart policies.
- [ ] Redis caching operates correctly when enabled.
- [ ] Redis can be disabled without breaking WordPress.
- [ ] FTPS supports authenticated, encrypted file transfers.
- [ ] The static showcase is accessible through NGINX.
- [ ] Adminer works when enabled and is unavailable when disabled.
- [ ] Monit reports the expected service availability states.
- [ ] All bonus services can operate together.
- [ ] The infrastructure can be rebuilt from the repository on a clean VM.

Detailed commands, expected results, and failure scenarios belong in [VALIDATION.md](VALIDATION.md).

## Documentation

| Document | Purpose |
|---|---|
| [README.md](../README.md) | Project overview and navigation |
| [USER_DOC.md](../USER_DOC.md) | User and administrator operations |
| [DEV_DOC.md](../DEV_DOC.md) | Developer setup and reference |
| [CONCEPTS.md](CONCEPTS.md) | Fundamental concepts and explanations |
| [BUILD_GUIDE.md](BUILD_GUIDE.md) | Step-by-step implementation |
| [BONUS.md](BONUS.md) | Bonus implementation and verification |
| [VALIDATION.md](VALIDATION.md) | Testing, troubleshooting, and defense preparation |

## References

- [Debian releases](https://www.debian.org/releases/)
- [Docker Engine documentation](https://docs.docker.com/engine/)
- [Docker Compose documentation](https://docs.docker.com/compose/)
- [Docker networking](https://docs.docker.com/engine/network/)
- [Docker storage volumes](https://docs.docker.com/engine/storage/volumes/)
- [NGINX documentation](https://nginx.org/en/docs/)
- [WordPress documentation](https://wordpress.org/documentation/)
- [PHP-FPM documentation](https://www.php.net/manual/en/install.fpm.php)
- [MariaDB documentation](https://mariadb.com/docs/server/)
- [Monit documentation](https://mmonit.com/monit/documentation/monit.html)
