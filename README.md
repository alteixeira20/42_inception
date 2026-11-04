*This project has been created as part of the 42 curriculum by paalexan.*

# Inception

A Docker-based infrastructure built from scratch, combining Linux system administration, containerization, networking, persistent storage, TLS, and service orchestration.

The project deploys a WordPress application with NGINX and MariaDB inside a Debian virtual machine, with optional services extending the infrastructure.

> [!IMPORTANT]
> **Project status: Debian VM provisioned; Docker implementation pending**
>
> Debian 12.15 has been installed in VirtualBox, with working NAT networking, passwordless SSH access from the Ubuntu host, and verified essential host utilities (git, make, curl, ca-certificates, openssl). The persistent host-only configuration is in place, but verification after reboot remains pending. Docker Engine, images, Compose files, and application services are not yet implemented or validated. The architecture below describes planned behavior, not observed runtime results.
>
> The mandatory infrastructure must work independently of every bonus service.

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
| `ftp` | vsftpd + FTPS | Encrypted WordPress file transfers | Bonus |
| `portfolio` | Lighttpd | Independent static developer portfolio | Bonus |
| `adminer` | Adminer + PHP-FPM | Database administration | Bonus |
| `monit` | Monit | Infrastructure availability monitoring | Bonus |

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
        FTP["FTPS"]
        Portfolio["Static Portfolio"]
        Adminer["Adminer"]
        Monit["Monit"]
        WV[("WordPress Volume")]
        DV[("MariaDB Volume")]
    end

    NGINX -->|"FastCGI"| WP
    WP -->|"SQL"| DB
    WP -.->|"Object cache"| Redis

    NGINX -.->|"HTTP"| Portfolio
    NGINX -.->|"FastCGI"| Adminer
    Adminer -.->|"SQL"| DB

    FTP -.-> WV
    WP --> WV
    NGINX --> WV
    DB --> DV

    Monit -.->|"Health checks"| WP
    Monit -.->|"Health checks"| DB

    classDef optional fill:#f3e8ff,stroke:#9333ea,color:#581c87
    class Redis,FTP,Portfolio,Adminer,Monit optional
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

Start all services:

```bash
make all
```

Start individual bonus groups:

```bash
make bonus
make adminer
```

### Management commands

| Command | Purpose |
|---|---|
| `make up` | Build and start mandatory services |
| `make bonus` | Enable general bonus services |
| `make adminer` | Enable Adminer on demand |
| `make all` | Build and start the complete infrastructure |
| `make down` | Stop the stack without deleting persistent data |
| `make restart` | Restart the infrastructure |
| `make status` | Inspect service status |
| `make logs` | View service logs |

The final behavior of these targets is defined by the root Makefile.

> [!WARNING]
> Persistent volumes must not be deleted during ordinary shutdown.
>
> Commands such as `docker compose down -v` can destroy database and website data.

### Access the infrastructure

| Interface | Address |
|---|---|
| WordPress | `https://paalexan.42.fr/` |
| WordPress administration | `https://paalexan.42.fr/wp-admin/` |
| Static portfolio | `https://paalexan.42.fr/showcase/` |
| Adminer | `https://paalexan.42.fr/adminer/` |

The portfolio and Adminer require their respective bonus services to be enabled.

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

The mandatory infrastructure is complete when:

- [ ] All three mandatory services use custom Dockerfiles.
- [ ] All service images use an allowed Debian base.
- [ ] NGINX serves WordPress over HTTPS on port 443.
- [ ] WordPress uses PHP-FPM and connects to MariaDB.
- [ ] Two required WordPress accounts exist.
- [ ] Both mandatory data stores use Docker named volumes.
- [ ] Persistent data resides under the required host directory.
- [ ] Credentials are absent from Git.
- [ ] Containers restart after eligible crashes.
- [ ] The stack can be rebuilt from the project source.

Bonus acceptance additionally requires working Redis caching, FTPS, an independent static website, Adminer, and the justified custom monitoring service.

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
