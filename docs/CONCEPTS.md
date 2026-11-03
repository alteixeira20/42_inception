
# Concepts

> [!IMPORTANT]
> **Purpose: Technical learning reference**
>
> This document explains the concepts required to understand and implement Inception, based on subject v5.4 and the decisions in [ARCHITECTURE.md](ARCHITECTURE.md).
>
> Each section provides a concise explanation, its relevance to Inception, and references for further study. Implementation instructions belong in [BUILD_GUIDE.md](BUILD_GUIDE.md).

## 1. The big picture

Inception combines virtualization, containerization, networking, storage, and service orchestration to run a complete web infrastructure.

```text
Physical Computer
└── Virtualization Platform (VirtualBox)
    └── Debian 12 Virtual Machine
        ├── Linux Kernel
        └── Docker Engine
            └── Docker Compose
                ├── NGINX
                ├── WordPress + PHP-FPM
                ├── MariaDB
                └── Bonus Services
```

The VM provides an isolated Linux environment. Docker creates and runs the containers inside that environment. Docker Compose coordinates the services, and the Makefile provides commands for operating the project.

### Essential terminology

| Concept | Definition |
|---|---|
| Hypervisor | Software that creates and manages virtual machines |
| Virtual machine | A virtual computer with its own operating system and kernel |
| Container | An isolated process environment sharing the host kernel |
| Docker Engine | Platform responsible for building images and managing containers |
| Dockerfile | Instructions defining how to build an image |
| Image | Immutable template containing an application and its dependencies |
| Container | Running or stopped instance created from an image |
| Service | A component declared in Docker Compose |
| Docker Compose | Tool for defining and operating multi-container applications |
| Makefile | File defining reusable commands for GNU Make |

<details>
<summary><strong>Deep dive: Virtual machines vs containers</strong></summary>

A **virtual machine** virtualizes hardware and runs a complete guest operating system.

A **container** uses Linux kernel features to isolate applications without requiring a separate kernel for each container.

Important mechanisms include:

- **Namespaces:** Isolate process IDs, networking, mounts, and other resources.
- **Control groups (cgroups):** Account for and limit resource consumption.
- **Filesystem layers:** Allow images to reuse read-only filesystem content.

Containers are generally lighter than VMs but do not provide the same hardware-level isolation boundary.

**In Inception:** Docker runs inside a Debian VM. The containers share the VM's Linux kernel, not independent kernels.

**References:**
- [Docker: What is a container?](https://www.docker.com/resources/what-container/)
- [Docker Engine architecture](https://docs.docker.com/get-started/docker-overview/)
- [Linux namespaces](https://man7.org/linux/man-pages/man7/namespaces.7.html)
- [Linux cgroups](https://docs.kernel.org/admin-guide/cgroup-v2.html)

</details>

## 2. Docker images and containers

An **image** describes what an application needs to run. A **container** is an instance of that image with its own runtime state.

```text
Dockerfile
    |
    v
docker build
    |
    v
Docker Image
    |
    v
docker run / docker compose up
    |
    v
Docker Container
```

An image can be used to create multiple containers. Each container has its own writable filesystem layer.

Removing a container does not remove its image, but data stored only in the container's writable layer is lost.

### Dockerfile instructions

| Instruction | Purpose |
|---|---|
| `FROM` | Select a base image |
| `RUN` | Execute commands during image construction |
| `COPY` | Copy files from the build context |
| `WORKDIR` | Set the working directory |
| `ENV` | Define image-level environment variables |
| `ARG` | Define build-time parameters |
| `EXPOSE` | Document an intended listening port, without publishing it |
| `USER` | Select the default execution user |
| `ENTRYPOINT` | Configure the container's main executable |
| `CMD` | Provide a default command or arguments |

**In Inception:** Every service requires its own Dockerfile, built from an allowed Debian 12 base image. Ready-made application images and the `latest` tag are forbidden.

<details>
<summary><strong>Deep dive: Image layers, build context, and caching</strong></summary>

Docker images consist of reusable filesystem layers.

When an instruction changes, Docker may need to rebuild that layer and subsequent dependent layers.

The **build context** is the set of files available to the Docker builder. A `.dockerignore` file excludes unnecessary or sensitive files from that context.

Good practices:

- Install only required packages.
- Keep build contexts small.
- Exclude secrets and unnecessary files.
- Combine related package-management operations.
- Avoid unnecessary build-time downloads.
- Use explicit base-image versions.

An image should contain the application and its dependencies, not runtime credentials or mutable database contents.

**References:**
- [Dockerfile reference](https://docs.docker.com/reference/dockerfile/)
- [Docker build cache](https://docs.docker.com/build/cache/)
- [Docker build context](https://docs.docker.com/build/concepts/context/)

</details>

## 3. Docker Compose and Make

Docker Compose defines how the containers operate together.

A Compose file can specify:

- Services and image builds.
- Container networking.
- Persistent volumes.
- Environment variables and secrets.
- Health checks and restart policies.
- Service dependencies.
- Optional profiles.

The Makefile is a convenient interface for invoking Compose operations consistently.

```text
Developer
    |
    v
Makefile
    |
    v
Docker Compose
    |
    v
Docker Engine
    |
    v
Containers / Networks / Volumes
```

**In Inception:** The Makefile must build and start the infrastructure using the Compose configuration.

### Docker Compose profiles

Profiles allow optional services to be enabled without starting every container.

| Profile | Services |
|---|---|
| Default | NGINX, WordPress, MariaDB |
| `bonus` | Redis, FTP, portfolio, Monit |
| `adminer` | Adminer |

Services without a profile are enabled by default.

> [!WARNING]
> Mandatory services must not depend unconditionally on services assigned to optional profiles.
>
> WordPress must function without Redis, and NGINX must start even when the optional web applications are absent.

**References:**
- [Docker Compose overview](https://docs.docker.com/compose/)
- [Compose file reference](https://docs.docker.com/reference/compose-file/)
- [Compose profiles](https://docs.docker.com/compose/how-tos/profiles/)
- [GNU Make documentation](https://www.gnu.org/software/make/manual/)

## 4. Networking and service discovery

Containers need networking to communicate with each other and, when authorized, with clients outside Docker.

A Docker bridge network connects containers through a virtual network managed by Docker.

Containers on the same user-defined bridge network can discover each other through Docker's internal DNS.

### Networks in Inception

| Network | Purpose |
|---|---|
| `app_net` | Web application and supporting service communication |
| `data_net` | Internal database and cache communication |

MariaDB and Redis connect only to the internal data network. WordPress connects to both networks because it must communicate with NGINX and the database.

> [!NOTE]
> An internal network prevents direct external connectivity through that network. A container connected to both networks can still communicate through its other network.
>
> Network membership is therefore an important security boundary.

### Service names vs IP addresses

Within a Docker network, services should be addressed by their Compose service names.

For example:

```text
wordpress:9000
mariadb:3306
redis:6379
```

These are internal service addresses, not public DNS names.

Container IP addresses may change when containers are recreated. Docker's service discovery allows the application to use stable names instead.

### Published ports vs internal ports

| Concept | Meaning |
|---|---|
| Listening port | Port on which an application accepts connections |
| Internal container port | Port used inside the container's network namespace |
| Published port | Host port mapped to a container port |
| `EXPOSE` | Dockerfile metadata, not a firewall rule or published port |

For example:

```yaml
ports:
  - "443:443"
```

This publishes container port 443 through host port 443.

In Inception, NGINX publishes port 443. MariaDB and Redis must not publish ports to the VM host.

<details>
<summary><strong>Deep dive: DNS, NAT, and network isolation</strong></summary>

**DNS (Domain Name System)** translates names into network addresses.

Two different resolution mechanisms are involved:

- `paalexan.42.fr` is resolved by the client machine using its configured name resolution.
- `mariadb`, `wordpress`, and other Compose service names are resolved inside their Docker networks.

**NAT (Network Address Translation)** allows Docker to map published host ports to container ports.

**Network isolation** limits which containers can communicate directly.

Inception prohibits host networking and legacy Docker links.

**References:**
- [Docker Compose networking](https://docs.docker.com/compose/how-tos/networking/)
- [Docker bridge driver](https://docs.docker.com/engine/network/drivers/bridge/)
- [Docker port publishing](https://docs.docker.com/engine/network/port-publishing/)

</details>

## 5. NGINX, HTTPS, and TLS

NGINX is the entry point for web requests.

Its responsibilities include:

- Accepting HTTPS connections.
- Negotiating TLS.
- Serving static resources.
- Forwarding PHP requests to PHP-FPM.
- Routing optional web applications.

### HTTPS and TLS

**HTTP** is an application protocol used for communication between web clients and servers.

**TLS (Transport Layer Security)** provides encryption, server authentication, and message integrity.

**HTTPS** is HTTP carried over TLS.

Inception accepts only TLS 1.2 or TLS 1.3 on port 443.

### TLS certificates

A TLS certificate binds an identity to a public key.

| Component | Purpose |
|---|---|
| Private key | Secret cryptographic key held by the server |
| Public key | Public counterpart used in the certificate |
| Certificate | Associates a public key with an identity |
| Certificate authority | Entity that signs certificates to establish trust |
| Self-signed certificate | Certificate signed by its own private key |

A locally generated certificate can provide encrypted connections, but browsers will not automatically trust it.

> [!IMPORTANT]
> Encryption and certificate trust are related but different properties. A self-signed certificate can enable TLS without providing trusted identity verification.

<details>
<summary><strong>Deep dive: What happens during a TLS connection?</strong></summary>

At a high level:

1. The browser connects to NGINX.
2. Client and server negotiate a supported TLS version and cryptographic parameters.
3. The server presents its certificate.
4. The browser validates the certificate against its trust configuration.
5. The connection establishes encryption keys.
6. HTTP messages are exchanged through the encrypted connection.

**References:**
- [NGINX SSL termination](https://docs.nginx.com/nginx/admin-guide/security-controls/terminating-ssl-http/)
- [Mozilla TLS recommendations](https://wiki.mozilla.org/Security/Server_Side_TLS)
- [TLS 1.3 specification](https://www.rfc-editor.org/rfc/rfc8446)

</details>

## 6. WordPress, PHP-FPM, and FastCGI

WordPress is a PHP-based content management system.

It generates dynamic web pages using application code and data stored in MariaDB.

**PHP-FPM (FastCGI Process Manager)** manages PHP worker processes and executes PHP scripts.

NGINX communicates with PHP-FPM using FastCGI, not HTTP.

### WordPress request lifecycle

```text
Browser
   |
   | HTTPS
   v
NGINX
   |
   | FastCGI
   v
PHP-FPM
   |
   v
WordPress
   |
   | SQL
   v
MariaDB
```

PHP-FPM executes the application logic and returns the result to NGINX, which sends the HTTP response to the browser.

Redis may participate as an optional object-cache layer.

### WordPress initialization

**WP-CLI** is a command-line interface for managing WordPress.

It can install WordPress, manage users, configure options, and perform maintenance tasks.

Inception uses WP-CLI to initialize the application reproducibly.

<details>
<summary><strong>Deep dive: Idempotent initialization</strong></summary>

An operation is **idempotent** when executing it repeatedly has the same intended effect as executing it once.

For example, a WordPress startup script should:

1. Check whether WordPress is already installed.
2. Initialize it only when necessary.
3. Check whether required users already exist.
4. Create missing users without duplicating existing accounts.
5. Preserve existing content and credentials.

Initialization must not reset the website every time the container restarts.

**References:**
- [PHP-FPM manual](https://www.php.net/manual/en/install.fpm.php)
- [NGINX FastCGI module](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html)
- [WP-CLI commands](https://developer.wordpress.org/cli/commands/)
- [WordPress user roles](https://wordpress.org/documentation/article/roles-and-capabilities/)

</details>

## 7. MariaDB and relational databases

MariaDB is a relational database management system.

WordPress stores information such as accounts, posts, settings, and metadata in database tables.

### Essential database concepts

| Concept | Meaning |
|---|---|
| Database | Organized collection of related information |
| Table | Structured collection of rows and columns |
| Row | Individual record |
| Column | Named attribute of a record |
| Primary key | Identifier used to uniquely distinguish rows |
| Foreign key | Constraint establishing a relationship between tables |
| SQL | Language used to query and modify relational data |
| Transaction | Group of operations handled as one logical unit |

### Database users vs WordPress users

These are separate authentication systems.

- **MariaDB users** authenticate to the database and receive SQL privileges.
- **WordPress users** authenticate to the website and receive application roles.

The WordPress database account should have only the privileges required for application operation.

**References:**
- [MariaDB documentation](https://mariadb.com/docs/server/)
- [MariaDB user management](https://mariadb.com/docs/server/reference/sql-statements/account-management-sql-statements/)
- [WordPress database description](https://codex.wordpress.org/Database_Description)

## 8. Persistent storage and Docker volumes

Container filesystems are not suitable for storing data that must survive container replacement.

Docker volumes provide storage with a lifecycle independent of the container using them.

### Storage types

| Type | Characteristics | Inception |
|---|---|---|
| Container writable layer | Removed with the container | Temporary runtime files |
| Named volume | Persistent storage managed by Docker | Required for MariaDB and WordPress |
| Bind mount | Maps a specific host path into the container | Prohibited for the two mandatory data stores |
| tmpfs | Temporary storage held in memory | Not required |

### Mandatory volumes

| Volume | Data |
|---|---|
| `mariadb_data` | Database files |
| `wordpress_data` | WordPress files and uploads |

Both must be Docker named volumes, with their data located under `/home/paalexan/data` on the VM host.

### Docker data-root

Docker Engine's `data-root` setting controls the location of Docker-managed data, including ordinary local named volumes.

The proposed architecture places Docker's data directory at `/home/paalexan/data`.

> [!NOTE]
> Docker Engine 29+ may store image layers and container snapshots through containerd outside `data-root`. The relevant requirement is that the mandatory named-volume contents reside under the required host directory.
>
> The actual volume mountpoints must be verified, not assumed.

<details>
<summary><strong>Deep dive: Persistence vs backups</strong></summary>

**Persistence** means application data can survive container removal and recreation.

**Backup** means a separate recoverable copy of data exists.

A named volume provides persistence, but it is not automatically a backup.

For example:

- Recreating MariaDB should preserve its database volume.
- Deleting the named volume can permanently destroy its contents.
- Losing the VM's disk can destroy the data even when Docker volumes were configured correctly.

The monitoring bonus does not replace database backups.

**References:**
- [Docker volumes](https://docs.docker.com/engine/storage/volumes/)
- [Docker storage overview](https://docs.docker.com/engine/storage/)
- [Docker daemon data directory](https://docs.docker.com/engine/daemon/)

</details>

## 9. Environment variables and secrets

Applications require configuration, but configuration and sensitive credentials should be handled differently.

### Configuration mechanisms

| Mechanism | Purpose |
|---|---|
| `.env` | Variables used by Docker Compose for interpolation |
| `environment` | Explicit environment variables passed into containers |
| `env_file` | File supplying container environment variables |
| Docker secrets | Restricted access to sensitive values as files |
| `.gitignore` | Prevents selected local files from being tracked by Git |

A Compose `.env` file does not automatically make all its variables available inside every container. Variables must be explicitly passed or referenced.

### Secrets in Inception

Credentials are stored in local ignored files and delivered through Docker Compose secrets.

Inside an authorized container, a secret is normally available at:

```text
/run/secrets/<secret_name>
```

The application or entrypoint script must read the secret file.

> [!CAUTION]
> Never commit passwords, API keys, TLS private keys, or real secret files.
>
> An ignored file is not protected from Git if it was already tracked. Removing secrets from the current working tree also does not erase them from earlier Git history.

<details>
<summary><strong>Deep dive: Why secrets instead of password environment variables?</strong></summary>

Environment variables are convenient but may be exposed through container inspection, process environments, logs, or debugging.

Compose secrets provide explicit per-service access to credential files.

They reduce some accidental exposure risks, but do not protect against a fully compromised container or host.

File-backed Compose secrets also involve file mounts. These are separate from the prohibited bind-mounted WordPress and MariaDB persistent volumes.

**References:**
- [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)
- [Compose variable interpolation](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/)
- [Git ignore documentation](https://git-scm.com/docs/gitignore)

</details>

## 10. Processes, PID 1, and container lifecycle

A container runs while its main process remains active.

**PID 1** is the first process inside the container's PID namespace. It has special responsibilities involving signals and child-process cleanup.

Services must run as genuine foreground processes.

### Foreground vs background processes

A foreground service process remains attached to the container's main process lifecycle.

A daemon that forks into the background can cause the container's initial process to exit, unexpectedly stopping the container.

The correct configuration depends on the service. For example, NGINX and PHP-FPM can be configured to remain in the foreground.

### Entrypoint scripts

An entrypoint script may initialize configuration before launching the service.

The `exec` command replaces the current shell process with the target executable.

```sh
#!/bin/sh
set -e

# Perform necessary initialization.

exec "$@"
```

This is a conceptual pattern, not a complete Inception entrypoint.

> [!WARNING]
> Commands such as `tail -f`, `sleep infinity`, and infinite loops used only to keep containers alive are forbidden by the subject.

<details>
<summary><strong>Deep dive: Signals and graceful shutdown</strong></summary>

When a container is stopped, Docker normally sends `SIGTERM` to its main process.

A properly configured process can respond by shutting down gracefully.

If it does not exit within the stop timeout, Docker may forcibly terminate it with `SIGKILL`.

Using the executable form of `ENTRYPOINT`, or ending an initialization script with `exec`, avoids unnecessary shell wrappers that interfere with signal delivery.

**References:**
- [Dockerfile ENTRYPOINT](https://docs.docker.com/reference/dockerfile/#entrypoint)
- [Docker stop](https://docs.docker.com/reference/cli/docker/container/stop/)
- [Linux signals](https://man7.org/linux/man-pages/man7/signal.7.html)

</details>

## 11. Health checks, dependencies, and restart policies

These mechanisms solve different problems.

| Mechanism | Responsibility |
|---|---|
| Health check | Reports service readiness or health |
| `depends_on` | Coordinates initial dependency startup |
| `service_healthy` | Waits for a dependency's passing health check during startup |
| Restart policy | Restarts a container after eligible termination |
| Monitoring | Observes service availability and reports failures |

A running container is not necessarily ready to serve requests.

For example, MariaDB may need initialization time after its main process starts.

WordPress should wait until MariaDB is ready before attempting installation.

> [!IMPORTANT]
> A failed health check does not automatically restart a standalone Docker container.
>
> Likewise, Compose startup dependencies do not guarantee continuous availability or automatically repair every failure.

**References:**
- [Compose startup order](https://docs.docker.com/compose/how-tos/startup-order/)
- [Docker restart policies](https://docs.docker.com/engine/containers/start-containers-automatically/)
- [Docker health checks](https://docs.docker.com/reference/dockerfile/#healthcheck)

## 12. Bonus service concepts

The bonus services introduce additional technologies without becoming mandatory dependencies.

<details>
<summary><strong>Redis: Object caching</strong></summary>

Redis is an in-memory data store.

WordPress can use Redis to cache reusable application objects, reducing repeated database operations.

**Object caching is not the same as full-page caching.**

Cached data is generally reconstructable, so a persistent Redis volume is not required for this design.

WordPress must continue working when Redis is disabled.

**References:**
- [Redis documentation](https://redis.io/docs/latest/)
- [Redis Object Cache plugin](https://wordpress.org/plugins/redis-cache/)

</details>

<details>
<summary><strong>FTP and FTPS: File transfers</strong></summary>

FTP transfers files between clients and servers.

FTP uses separate control and data connections.

**Active mode:** The server establishes the data connection to the client.

**Passive mode:** The client connects to a data port advertised by the server.

Passive mode is generally easier to use through NAT and firewalls when its port range and advertised address are configured correctly.

**FTPS** adds TLS encryption to FTP.

Explicit FTPS begins on the standard FTP control port and upgrades the connection using TLS.

FTPS and SFTP are different protocols. SFTP operates over SSH and is not the selected FTP implementation.

**In Inception:** `vsftpd` provides explicit FTPS with a restricted account and access to the WordPress volume.

**References:**
- [vsftpd project](https://security.appspot.com/vsftpd.html)
- [FTP specification](https://www.rfc-editor.org/rfc/rfc959)
- [FTP security extensions](https://www.rfc-editor.org/rfc/rfc4217)

</details>

<details>
<summary><strong>Static websites vs dynamic applications</strong></summary>

A **static website** serves prebuilt resources such as HTML, CSS, JavaScript, and images.

A **dynamic application** can generate responses using application code and stored data.

In Inception:

| WordPress | Static portfolio |
|---|---|
| PHP-based application | HTML, CSS, JavaScript |
| Uses MariaDB | No database required |
| Executed using PHP-FPM | Served using Lighttpd |
| Mandatory service | Bonus service |

The WordPress website presents the Inception infrastructure.

The independent static website serves as a developer portfolio.

**Reference:** [Lighttpd documentation](https://redmine.lighttpd.net/projects/lighttpd/wiki)

</details>

<details>
<summary><strong>Adminer: Database administration</strong></summary>

Adminer is a database administration application.

It allows an authenticated database user to inspect and manage database structures and data through a web interface.

**In Inception:**

- Adminer runs inside a dedicated container.
- NGINX provides the HTTPS entry point.
- Adminer is protected by additional authentication.
- Its Compose profile is disabled by default.

Adminer is an administrative tool, not a substitute for database access control or backups.

**Reference:** [Adminer](https://www.adminer.org/en/)

</details>

<details>
<summary><strong>Monit: Infrastructure monitoring</strong></summary>

Monit monitors service availability and system conditions.

It can check whether remote services respond through network protocols.

In Inception, it observes the application without requiring privileged access to the Docker daemon.

Monit does not need the Docker socket to perform external network checks.

Three concepts must be distinguished:

- **Monitoring:** Detecting and reporting abnormal conditions.
- **Health checking:** Evaluating a service's current health.
- **Recovery:** Taking action to restore a failed service.

The selected Monit design prioritizes passive monitoring. Docker remains responsible for container restart policies.

**Reference:** [Monit manual](https://mmonit.com/monit/documentation/monit.html)

</details>

## 13. Essential Docker commands

These commands will be useful during implementation and evaluation.

| Command | Purpose |
|---|---|
| `docker ps -a` | List running and stopped containers |
| `docker image ls` | List local images |
| `docker volume ls` | List Docker volumes |
| `docker network ls` | List Docker networks |
| `docker logs <container>` | Read container logs |
| `docker inspect <container>` | Inspect container configuration and state |
| `docker volume inspect <volume>` | Inspect volume configuration and location |
| `docker exec -it <container> sh` | Open a shell inside a running container |
| `docker compose config` | Validate and render the Compose configuration |
| `docker compose ps` | Show Compose service status |
| `docker compose logs` | Inspect Compose service logs |

Compose commands must be executed with the correct project configuration and working directory.

> [!CAUTION]
> `docker compose down` removes project containers and networks but normally preserves named volumes.
>
> `docker compose down -v` also removes declared named volumes unless marked external. Do not use it when persistent data must be preserved.

The exact project commands and Makefile targets will be defined in [BUILD_GUIDE.md](BUILD_GUIDE.md).

## 14. Common misconceptions

| Misconception | Correct understanding |
|---|---|
| A container is a lightweight VM | A container shares its host kernel |
| An image and a container are the same | An image is a template; a container is an instance |
| `EXPOSE` publishes a port | Published ports require runtime configuration |
| Containers need fixed IP addresses | Docker DNS resolves service names |
| A named volume is a backup | It provides persistence, not an independent recovery copy |
| `.env` values automatically reach every container | Container environment injection must be configured |
| A container running means it is ready | Startup and application readiness are different |
| A health check restarts unhealthy containers | Health reporting and restart behavior are separate |
| HTTPS and TLS are different alternatives | HTTPS uses TLS to secure HTTP |
| NGINX speaks HTTP to PHP-FPM | It uses FastCGI |
| FTP, FTPS, and SFTP are interchangeable | They are different protocol arrangements |
| Redis is necessary for WordPress | Redis is an optional optimization |
| A bonus service must always run | Compose profiles can activate optional services |

## Further reading

The following resources provide the authoritative technical background for the concepts introduced here:

- [Docker documentation](https://docs.docker.com/)
- [Docker Compose specification](https://docs.docker.com/reference/compose-file/)
- [Debian documentation](https://www.debian.org/doc/)
- [NGINX documentation](https://nginx.org/en/docs/)
- [WordPress developer resources](https://developer.wordpress.org/)
- [PHP documentation](https://www.php.net/manual/en/)
- [MariaDB server documentation](https://mariadb.com/docs/server/)
- [GNU Make manual](https://www.gnu.org/software/make/manual/)

For the actual infrastructure design, see [ARCHITECTURE.md](ARCHITECTURE.md). For implementation steps, see [BUILD_GUIDE.md](BUILD_GUIDE.md).
