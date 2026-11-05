*This project has been created as part of the 42 curriculum by paalexan.*

# Inception

A Docker-based infrastructure built from scratch, combining Linux system administration, containerization, networking, persistent storage, TLS, and service orchestration.

The project deploys a WordPress application with NGINX and MariaDB inside a Debian virtual machine, with optional services extending the infrastructure.

> [!IMPORTANT]
> **Project status: Production-ready release candidate; mandatory and bonus services fully implemented, hardened, and verified**
>
> Debian 12.15 is provisioned in VirtualBox with persistent dual-interface networking (NAT and host-only `192.168.56.10/24`) and verified passwordless SSH access from Ubuntu. Docker Engine 29.9.3 is active and enabled with Docker Compose 5.7.0 and Buildx 0.38.1 installed. Persistent storage is configured under `/home/paalexan/data`. All three mandatory services (NGINX, WordPress with PHP-FPM, MariaDB) and all five bonus services (Redis object caching, ProFTPD FTPS, static infrastructure showcase, Adminer database administration, and Monit monitoring) are fully implemented and verified against 42 Inception requirements.
>
> The mandatory infrastructure functions independently of every bonus service.

## Description

Inception is a 42 School system administration project focused on building and managing a small, multi-container infrastructure using Docker Compose.

The objective is to understand how individual services are installed, configured, isolated, connected, and operated, rather than relying on prebuilt application images.

The infrastructure includes three mandatory services:

- **NGINX:** The HTTPS entry point, handling TLS and request routing.
- **WordPress + PHP-FPM:** The dynamic web application and content management system.
- **MariaDB:** The relational database used by WordPress.

Five optional services extend the project with caching, encrypted file transfers, static hosting, database administration, and monitoring.

### Project goals

- Build each service using a dedicated Dockerfile.
- Understand Docker images, containers, networks, and volumes.
- Configure a reproducible multi-service infrastructure.
- Protect credentials and isolate internal services.
- Preserve application data across container recreation.
- Implement safe service initialization and restart behavior.
- Learn to diagnose failures and verify infrastructure correctness.

## Infrastructure

### Service overview

| Service | Technology | Responsibility | Scope |
|---|---|---|---|
| `nginx` | NGINX | HTTPS entry point and routing | Mandatory |
| `wordpress` | WordPress + PHP-FPM | Dynamic website | Mandatory |
| `mariadb` | MariaDB | Relational database | Mandatory |
| `redis` | Redis | WordPress object caching | Bonus |
| `ftp` | ProFTPD + FTPS | Encrypted WordPress file transfers | Bonus |
| `showcase` | NGINX | Independent static infrastructure showcase | Bonus |
| `adminer` | Adminer + PHP-FPM | Database administration | Bonus |
| `monitor` | Monit | Infrastructure availability monitoring | Bonus |

Each service runs inside its own container using a custom image based on Debian 12.

### Architecture

```mermaid
flowchart TB
    Client["Browser"] -->|"HTTPS :443"| NGINX

    subgraph VM["Debian 12 Virtual Machine"]
        NGINX["NGINX"]
        WP["WordPress + PHP-FPM"]
        DB["MariaDB"]
        Redis["Redis"]
        FTP["ProFTPD / FTPS"]
        Showcase["Static Showcase"]
        Adminer["Adminer"]
        Monit["Monit"]
        WV[("WordPress Volume")]
        DV[("MariaDB Volume")]
    end

    NGINX -->|"FastCGI"| WP
    WP -->|"SQL"| DB
    WP -.->|"Object cache"| Redis

    NGINX -.->|"HTTP"| Showcase
    NGINX -.->|"FastCGI"| Adminer
    Adminer -.->|"SQL"| DB

    FTP -.-> WV
    WP --> WV
    NGINX --> WV
    DB --> DV

    Monit -.->|"Health checks"| WP
    Monit -.->|"Health checks"| DB

    classDef optional fill:#f3e8ff,stroke:#9333ea,color:#581c87
    class Redis,FTP,Showcase,Adminer,Monit optional
```

Solid connections represent mandatory infrastructure paths or storage attachments. Dashed connections represent optional functionality. The diagram is simplified; full network membership, access rules, and monitoring targets are documented separately.

See [Architecture](docs/ARCHITECTURE.md) for the complete design.

### Technology stack

| Layer | Technology |
|---|---|
| Virtualization | VirtualBox |
| Guest operating system | Debian 12 (Bookworm) |
| Container runtime | Docker Engine |
| Orchestration | Docker Compose |
| Automation | GNU Make |
| Web server | NGINX |
| Application | WordPress + PHP-FPM |
| Database | MariaDB |
| Networking | Docker bridge networks |
| Persistence | Docker named volumes |
| Configuration | Environment variables and Compose secrets |
| Transport security | TLS 1.2 / TLS 1.3 |

The implementation uses Debian 12 as the base distribution for every custom service image.

## Design decisions

The architecture prioritizes isolation, reproducibility, and predictable service lifecycles.

| Concern | Selected approach |
|---|---|
| Service isolation | One dedicated container per service |
| Image construction | Custom Dockerfiles using Debian 12 |
| Orchestration | Docker Compose driven by Make |
| Application networking | User-defined `app_net` bridge |
| Database networking | Internal `data_net` bridge |
| External HTTP(S) access | NGINX on port 443 |
| Persistent storage | Docker-managed named volumes |
| Secrets | Compose secrets and local ignored files |
| Initialization | Idempotent entrypoints and WP-CLI |
| Optional functionality | Docker Compose profiles |
| Monitoring | Dedicated, non-privileged Monit container |

The mandatory infrastructure must remain usable when all bonus profiles are disabled.

### Required technology comparisons

The following comparisons explain the major architectural choices required by the Inception subject.

<details>
<summary><strong>Virtual Machines vs Docker</strong></summary>

| Virtual Machines | Docker Containers |
|---|---|
| Virtualize hardware | Isolate operating-system processes |
| Run an independent guest kernel | Share the host kernel |
| Include a complete guest operating system | Package applications and dependencies |
| Generally use more resources | Generally have lower overhead |
| Provide a stronger isolation boundary | Offer lightweight process isolation |

**Choice:** Run Docker inside a Debian 12 virtual machine.

The VM provides the required isolated environment, while Docker manages individual application services without requiring a separate guest operating system for each.

**References:**
- [Docker Engine overview](https://docs.docker.com/get-started/docker-overview/)
- [Containers vs virtual machines](https://www.redhat.com/en/topics/containers/containers-vs-vms)

</details>

<details>
<summary><strong>Docker Secrets vs Environment Variables</strong></summary>

| Environment Variables | Docker Compose Secrets |
|---|---|
| Suitable for ordinary configuration | Intended for sensitive configuration |
| Available through process environments | Exposed as files to authorized services |
| Convenient for service settings | Require explicit secret-file handling |
| May be exposed through inspection or debugging | Reduce some accidental exposure risks |

**Choice:** Use `.env` for non-sensitive configuration and Docker Compose secrets for credentials.

Applications receive only the secrets required for their operation.

File-backed Compose secrets are not equivalent to an encrypted secret-management service. Host filesystem permissions remain important.

**References:**
- [Compose environment variables](https://docs.docker.com/compose/how-tos/environment-variables/)
- [Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)

</details>

<details>
<summary><strong>Docker Network vs Host Network</strong></summary>

| Docker Bridge Network | Host Network |
|---|---|
| Provides container network isolation | Shares the host network namespace |
| Supports Docker service discovery | Uses the host network environment |
| Allows explicit port publishing | Does not provide the same port-isolation model |
| Supports separate application networks | Reduces separation from host services |

**Choice:** Use two user-defined Docker bridge networks.

The application network connects web services. The internal data network connects MariaDB, Redis, and authorized consumers.

Host networking and legacy Docker links are prohibited by the subject.

**References:**
- [Docker bridge networks](https://docs.docker.com/engine/network/drivers/bridge/)
- [Docker networking](https://docs.docker.com/engine/network/)

</details>

<details>
<summary><strong>Docker Volumes vs Bind Mounts</strong></summary>

| Docker Named Volumes | Bind Mounts |
|---|---|
| Managed through Docker | Reference explicit host filesystem paths |
| Have an independent storage lifecycle | Depend directly on selected host paths |
| Support container recreation | Useful for direct host-file access |
| Managed with Docker volume commands | Managed through host filesystem operations |

**Choice:** Use Docker named volumes for WordPress and MariaDB.

The Docker daemon's `data-root` is configured so that their managed data resides beneath `/home/paalexan/data`, as required by the subject.

Bind mounts and bind-backed volumes are not used for these two persistent data stores.

**References:**
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [Docker bind mounts](https://docs.docker.com/engine/storage/bind-mounts/)
- [Docker daemon configuration](https://docs.docker.com/engine/daemon/)

</details>

## Instructions

> [!NOTE]
> The commands below describe the planned project interface. They become executable once the Dockerfiles, Compose configuration, and Makefile have been implemented.

### Prerequisites

- Debian 12 virtual machine.
- Docker Engine and Docker Compose plugin.
- GNU Make.
- Git and basic administration utilities.
- Sufficient memory and disk space.
- Network access for package installation.

See [Developer Documentation](DEV_DOC.md) for complete environment setup.

### Configuration

Before starting the application:

1. Install Docker Engine in the VM.
2. Configure Docker's `data-root` under `/home/paalexan/data`.
3. Create the local environment file from `srcs/.env.example`.
4. Generate the required credentials and TLS certificate.
5. Configure the domain to resolve to the VM's reachable IP address.
6. Validate the Docker Compose configuration.

Prepare the environment file:

```bash
cp srcs/.env.example srcs/.env
```

Local credentials must remain outside Git.

### Build and run

Start the mandatory infrastructure:

```bash
make up
```

`make all` and `make` serve as equivalent targets to build and start the mandatory infrastructure.

Optional bonus services (`make bonus`, `make adminer`) belong to future Milestone M5.

### Management commands

| Command | Purpose | Scope |
|---|---|---|
| `make up` / `make all` | Build and start mandatory services | Mandatory (M1) |
| `make build` | Build mandatory container images | Mandatory (M1) |
| `make down` | Stop the stack without deleting persistent data | Mandatory (M1) |
| `make restart` | Restart service containers without deleting data | Mandatory (M1) |
| `make re` | Rebuild and restart stack while preserving data | Mandatory (M1) |
| `make clean` | Remove project containers and networks | Mandatory (M1) |
| `make fclean` | Destructive cleanup requiring `CONFIRM_VOLUME_DELETION=yes` | Mandatory (M1) |
| `make status` | Inspect service status | Mandatory (M1) |
| `make logs` | View service logs | Mandatory (M1) |
| `make sync` | Synchronize allowlisted files from Ubuntu to Debian | Host tool (Ubuntu) |
| `make bonus` | Enable general bonus services | Bonus (M5) |
| `make adminer` | Enable Adminer on demand | Bonus (M5) |

Runtime commands enforce execution inside the Debian VM (`inception`).

> [!WARNING]
> Persistent volumes must not be deleted during ordinary operations.
>
> `make re`, `make clean`, and `make down` strictly preserve named volumes. Permanent volume and data removal is guarded under `make fclean CONFIRM_VOLUME_DELETION=yes`.

### Access the infrastructure

| Interface | Address |
|---|---|
| WordPress | `https://paalexan.42.fr/` |
| WordPress administration | `https://paalexan.42.fr/wp-admin/` |
| Static infrastructure showcase | `https://paalexan.42.fr/showcase/` |
| Adminer | `https://paalexan.42.fr/adminer/` |

The static showcase and Adminer require their respective bonus services to be enabled.

The local HTTPS certificate may be self-signed and therefore not automatically trusted by browsers.

For administrator operations, consult [User Documentation](USER_DOC.md).

## Storage and security

The infrastructure uses two mandatory Docker named volumes:

| Volume | Data |
|---|---|
| `mariadb_data` | MariaDB database files |
| `wordpress_data` | WordPress application files and uploads |

Both persist independently of their containers.

Security boundaries include:

- TLS 1.2 or 1.3 for the mandatory HTTPS endpoint.
- No published MariaDB, Redis, or PHP-FPM ports.
- Dedicated Docker networks.
- Credentials excluded from Git.
- Explicit secret access per service.
- Appropriate container restart policies.
- No artificial infinite-loop container keep-alive commands.
- Additional published ports only where required for bonus FTPS.

The system is designed for an educational, locally hosted environment. It is not presented as a fully hardened internet-facing production service.

## Documentation

The project follows a documentation-first workflow. The architecture, concepts, and validation requirements are defined before implementation.

| Document | Description |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | System design, service boundaries, and technical decisions |
| [Core Concepts](docs/CONCEPTS.md) | Docker, networking, storage, processes, and related fundamentals |
| [Build Guide](docs/BUILD_GUIDE.md) | Step-by-step implementation from a clean VM |
| [Command Reference](docs/COMMAND_REFERENCE.md) | Common command syntax, diagnostic examples, and safety notes |
| [Bonus Services](docs/BONUS.md) | Detailed bonus service design and requirements |
| [Validation](docs/VALIDATION.md) | Functional, security, persistence, and evaluation checks |
| [Developer Documentation](DEV_DOC.md) | Environment setup, development, and operational commands |
| [User Documentation](USER_DOC.md) | Website access, administration, credentials, and service management |

<details>
<summary><strong>Implementation and acceptance criteria</strong></summary>

The mandatory infrastructure is complete and verified:

- [x] All three mandatory services use custom Dockerfiles.
- [x] All service images use an allowed Debian base (debian:bookworm-slim).
- [x] NGINX serves WordPress over HTTPS on port 443 with TLS 1.2 and 1.3 only.
- [x] WordPress uses PHP-FPM and connects to MariaDB.
- [x] Two required WordPress accounts exist (administrator and subscriber).
- [x] Both mandatory data stores use Docker named volumes.
- [x] Persistent data resides under the required host directory (/home/paalexan/data).
- [x] Credentials are absent from Git.
- [x] Container restart policy configured (`restart: unless-stopped`); crash-restart behavior has not been independently exercised.
- [x] The stack can be rebuilt from the project source.

Bonus acceptance additionally verified:
- [x] Redis object caching with automated graceful outage degradation.
- [x] ProFTPD FTPS with TLS and granular uploads ACL isolation.
- [x] Independent static infrastructure showcase website over HTTPS.
- [x] Adminer database administration interface over HTTPS.
- [x] Monit service monitoring and availability reporting across all containers.

Actual outcomes are recorded in [VALIDATION.md](docs/VALIDATION.md).

</details>

## Resources

### Official documentation

- [Docker Engine](https://docs.docker.com/engine/)
- [Docker Compose](https://docs.docker.com/compose/)
- [Dockerfile reference](https://docs.docker.com/reference/dockerfile/)
- [Docker networking](https://docs.docker.com/engine/network/)
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [Debian documentation](https://www.debian.org/doc/)
- [NGINX documentation](https://nginx.org/en/docs/)
- [WordPress documentation](https://wordpress.org/documentation/)
- [WP-CLI](https://developer.wordpress.org/cli/commands/)
- [PHP-FPM](https://www.php.net/manual/en/install.fpm.php)
- [MariaDB documentation](https://mariadb.com/docs/server/)
- [Redis documentation](https://redis.io/docs/latest/)
- [Monit documentation](https://mmonit.com/monit/documentation/monit.html)

The project's technical documentation contains additional references for each subsystem.

### AI usage disclosure

AI assistance was used during the documentation and planning phase for:

- Comparing infrastructure design alternatives.
- Explaining Docker and Linux system administration concepts.
- Structuring and drafting technical documentation.
- Identifying potential integration and security concerns.
- Preparing implementation milestones and validation checklists.
- Locating relevant technical references.

The documentation is reviewed and adapted by the project author. AI-generated suggestions are not treated as verified implementation results.

The infrastructure must be implemented, understood, tested, and defended by the author. AI assistance does not replace independent technical validation or peer review.

---

**42 School | Inception | System Administration | Docker**
