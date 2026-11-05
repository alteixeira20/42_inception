# Command Reference

> Status: practical syntax reference for the planned Inception stack. Commands for Docker services require those services to be implemented and running. This page is not a claim of completed functionality.
>
> Start in the repository root unless noted. Run SSH client commands on the Ubuntu host; run Linux, Docker, and Make commands inside the Debian VM. Never commit credentials or private keys.

## How to read command syntax

| Notation | Meaning | Example |
|---|---|---|
| `<value>` | Replace with a real value, without the angle brackets | `<service>` becomes `nginx` |
| `[option]` | Optional part; do not type the brackets | `[-f file]` |
| `...` | More arguments may follow | `command arg1 ...` |
| `# comment` | Explanation in a shell snippet, not a required argument | `# read-only` |
| `sudo` | Run with administrator privileges | `sudo systemctl status ssh` |
| `&&` | Run the next command only if the previous one succeeds | `cd project && git status` |

A pipe (`|`) sends the output of one command into another, for example `docker ps | grep nginx`.

Common flags: `-a` usually means all, `-d` detached for Compose, `-f` selects a file for Compose, `-it` enables an interactive terminal for Docker, `-n` means line numbers for grep, `-r` recursive for grep, `--build` builds images before starting, and `--tail=N` limits log lines. Flags depend on the command: always inspect `<command> --help` when unsure.

## Quick lookup

| Goal | Command |
|---|---|
| Open the VM from Ubuntu | `ssh inception` |
| Run one VM command from Ubuntu | `ssh inception 'hostname && uptime'` |
| Check interfaces | `ip -br address` |
| Check default gateway | `ip route` |
| Check available disk | `df -h` |
| Verify SSH service | `systemctl is-active ssh` |
| Verify installed utilities | `dpkg-query -W git make curl ca-certificates openssl rsync` |
| Check branch and changes | `git status -sb` |
| Preview the default Make target | `make -n` (after the Makefile exists) |
| Build and start mandatory services | `make` (planned default target) |
| List running containers | `docker ps` |
| View container logs | `docker logs --tail=100 <container>` |
| Show managed volumes | `docker volume ls` |
| Show Docker networks | `docker network ls` |
| Show published TCP ports | `ss -lntp` |
| Check website headers | `curl -k -I https://paalexan.42.fr/` (after setup) |

## 1. Ubuntu to Debian via SSH

~~~bash
ssh inception                            # Interactive session
ssh inception 'whoami && hostname && pwd' # Run once and disconnect
ssh -G inception | grep -E '^(hostname|user|port|identityfile) '  # Effective SSH settings
~~~

The `inception` alias is configured **on the Ubuntu host** in `~/.ssh/config`. The private key `~/.ssh/id_ed25519_inception` stays on Ubuntu and must not be copied into this repository. `ssh inception` works without a password, and network persistence after reboot was verified on November 4, 2026.

## 2. Debian system and network

~~~bash
cat /etc/os-release                # Installed distribution
hostnamectl                        # Hostname and system information
ip -br address                     # Compact interface/IP listing
ip route                           # Routing table and default gateway
ip route get 1.1.1.1               # Interface selected for outbound traffic
cat /etc/network/interfaces        # Main ifupdown configuration
ls -la /etc/network/interfaces.d/  # Additional interface files
/sbin/ifquery enp0s8               # Parse interface settings (explicit /sbin path)
systemctl is-enabled ssh           # SSH auto-start state
systemctl is-active ssh            # SSH running state
systemctl status ssh --no-pager    # Details, including recent status
journalctl -u ssh -n 50 --no-pager  # Recent SSH logs
df -h                              # Filesystem capacity
free -h                            # RAM and swap
locale                             # Configured system locales
dpkg-query -W git make curl ca-certificates openssl rsync # Installed versions of host tools
docker --version                   # Docker Engine version
docker compose version             # Docker Compose plugin version
docker buildx version              # Docker Buildx plugin version
apt-cache policy <package>         # Available package versions and source repos
apt-get --simulate install <package> # Dry-run package transaction
curl -sI https://deb.debian.org | head -n 5 # Outbound HTTPS connectivity and DNS test
sudo apt update                    # Refresh package indexes
sudo apt install <package>         # Install one package
~~~

Current local design: `enp0s3` uses NAT/DHCP for internet; `enp0s8` uses host-only networking (`192.168.56.10/24`) to reach Ubuntu. Dual-interface configuration and SSH accessibility persisted across the November 4, 2026 reboot.

## 3. Files and inspection

~~~bash
pwd                        # Current directory
ls -la                     # Including hidden files
cd <directory>             # Change directory
mkdir -p <directory>       # Create nested directories
cp <source> <destination>  # Copy a file
mv <old> <new>             # Rename/move
grep -Rni 'pattern' srcs/  # Search files with line numbers
find srcs -name Dockerfile -type f
head -n 30 <file>          # First 30 lines
tail -n 50 <file>          # Last 50 lines
less <file>                # Read a long file interactively
~~~

Do not print secret files, `.env` credentials, or private keys into logs or shared terminals.

## 4. Git workflow

~~~bash
git status -sb                         # Current branch and change summary
git diff                               # Unstaged changes
git diff --cached                      # Staged changes
git diff --check                       # Whitespace errors
git log --oneline -n 8                 # Recent history
git branch -a                          # Local and remote branches
git switch -c <new-branch>             # Create a focused working branch
git add <path>                         # Stage an intended file
git commit -m "docs: update notes"     # Commit staged changes
git push -u origin <new-branch>        # Publish branch
git fetch origin                       # Refresh remote refs
~~~

Inspect `git diff --cached` before committing. Do not add passwords, private keys, generated database state, or personal machine secrets to Git.

## 5. Source synchronization

Run these commands on the Ubuntu host to synchronize project files to Debian:

~~~bash
./scripts/deploy.sh --dry-run              # Preview file synchronization
./scripts/deploy.sh                        # Deploy allowlisted files to Debian VM
make sync                                  # Convenience Make target invoking deploy.sh
~~~

## 6. Docker Engine

These commands apply **after Docker is installed**. Docker normally requires root privileges; a user with Docker group access effectively has root-equivalent access to the VM.

~~~bash
docker version                         # Client and server versions
docker info                            # Daemon configuration
docker info --format '{{.DockerRootDir}}' # Docker data root
docker ps                              # Running containers
docker ps -a                           # All containers
docker images                          # Local images
docker volume ls                       # Named volumes
docker volume inspect <volume>         # Mountpoint and volume metadata
docker network ls                      # Networks
docker network inspect <network>       # Connected containers and settings
docker inspect <container>             # Full container configuration
docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' <container>
docker logs --tail=100 <container>     # Recent container output
docker logs --follow <container>       # Stream logs; Ctrl+C to stop
docker exec -it <container> sh         # Shell if installed in container
~~~

A volume's `Mountpoint` must be inspected to confirm its actual data location. For this project, both mandatory named volumes must reside under `/home/paalexan/data/`. Docker networks and VirtualBox interfaces are different layers.

## 6. Docker Compose and Make

From the **repository root**, define the same temporary Compose helper used by the developer guide:

~~~bash
dc() {
    docker compose --env-file srcs/.env -f srcs/docker-compose.yml "$@"
}
~~~

~~~bash
dc config --quiet                      # Syntax and interpolation checks
dc config --services                   # Services in the default configuration
dc ps                                  # Services and health
dc logs --tail=100                     # Combined logs
dc logs --tail=100 nginx               # One service
dc build <service>                     # Build a service image
dc up -d --build                       # Build/start default services
dc up -d --build <service>             # Rebuild/start one service
dc exec <service> <command>            # Command in a running service
dc down                                # Stop/remove project containers and networks
dc --profile bonus --profile adminer config --services
~~~

The helper lasts only for the current shell session. Check `DEV_DOC.md` for current Make target definitions, and preview commands with `make -n <target>`. **Do not assume any of these commands work before the stack is implemented.**

The root `Makefile` must build and set up the application through Docker Compose. The default `make` target should start the mandatory stack and not require bonus profiles.

## 7. WordPress and MariaDB (after implementation)

~~~bash
dc exec wordpress php -v
dc exec wordpress wp --info              # Only if WP-CLI is installed
dc exec -u www-data wordpress wp user list --path=/var/www/html --fields=ID,user_login,roles --format=table
dc exec mariadb mariadb -u <db_user> -p
~~~

The `wp` executable, runtime account, working directory, and database client must match the actual Dockerfiles. If WP-CLI cannot find WordPress, specify its configured `--path`. The database `-p` flag prompts for a password instead of placing it in the shell history. Verify page editing and comment creation in the browser, not solely via CLI.

## 8. Website, DNS, ports, and TLS (after implementation)

~~~bash
getent hosts paalexan.42.fr
ss -lntp
curl -k -I https://paalexan.42.fr/
curl -v -I http://paalexan.42.fr/
curl -k -I --resolve paalexan.42.fr:443:<VM_IP> https://paalexan.42.fr/
openssl s_client -connect paalexan.42.fr:443 -servername paalexan.42.fr -tls1_2 -brief </dev/null
openssl s_client -connect paalexan.42.fr:443 -servername paalexan.42.fr -tls1_3 -brief </dev/null
~~~

`-k` skips certificate trust checks for local development; it is not a substitute for checking the negotiated TLS version. NGINX must use TLS 1.2/1.3 and port 443 for the mandatory infrastructure, without publishing port 80. Bonus FTP may require extra ports.

## 9. Troubleshooting order

1. Confirm you are in the right machine and directory: `hostname`, `pwd`, `git status -sb`.
2. Confirm network and disk state: `ip route`, `df -h`, `ss -lntp`.
3. Validate Compose syntax: `dc config --quiet`.
4. Check service state: `dc ps`, `dc logs --tail=100 <service>`.
5. Inspect the failing layer: `docker inspect <container>`, `docker volume inspect <volume>`, `docker network inspect <network>`.
6. Change one cause at a time, rebuild only what is affected, and retest.

## 10. Commands requiring extra care

| Command or action | Why it matters |
|---|---|
| `sudo reboot` | Disconnects SSH; network settings must survive boot |
| `dc down` | Removes project containers and networks, **not** named volumes by default |
| `dc down -v` | Deletes project named volumes and may destroy stored WordPress/MariaDB data |
| `docker volume rm <volume>` | Deletes persistent data in that volume |
| `docker system prune` | Removes unused Docker resources; effects depend on options |
| `git reset --hard` | Discards local tracked-file changes |
| `git push --force` | Rewrites remote branch history |
| `rm -rf <path>` | Recursively deletes files without confirmation |

Never run destructive cleanup on the Ubuntu host or on a VM holding data you intend to keep. Use a disposable or backed-up state for clean-install tests. Ordinary restarts and application updates must retain named volumes.

## Related documentation

- [Developer documentation](../DEV_DOC.md)
- [Build guide](BUILD_GUIDE.md)
- [Validation and acceptance checks](VALIDATION.md)
- [Core concepts](CONCEPTS.md)
- [User documentation](../USER_DOC.md)
