# ==============================================================================
# Inception Root Makefile
# Orchestrates mandatory services (NGINX, WordPress/PHP-FPM, MariaDB)
# via Docker Compose.
# ==============================================================================

NAME         := inception

# Host boundary configuration
# Runtime commands must execute strictly inside the Debian Inception VM.
# Ubuntu is strictly the development and source synchronization host.
override TARGET_HOST := inception

# Directories and configuration files
SRCS_DIR     := srcs
COMPOSE_FILE := $(SRCS_DIR)/docker-compose.yml
ENV_FILE     := $(SRCS_DIR)/.env
ENV_EXAMPLE  := $(SRCS_DIR)/.env.example

# Optional sudo wrapper for Debian environments where docker requires root privileges
SUDO         ?=

# Determine whether the env file exists to supply to docker compose
ENV_ARG      := $(shell [ -f $(ENV_FILE) ] && echo "--env-file $(ENV_FILE)")
COMPOSE      := $(SUDO) docker compose $(ENV_ARG) -f $(COMPOSE_FILE)

# Default target: build and start mandatory services
all: up

# Build container images for mandatory services
build: check-host check-env
	$(COMPOSE) build

# Build and start mandatory services in detached mode
up: check-host check-env
	$(COMPOSE) up -d --build

# Restart existing containers without recreating them or deleting persistent data
restart: check-host check-env
	$(COMPOSE) restart

# Stop containers without removing them
stop: check-host
	$(COMPOSE) stop

# Start existing stopped containers
start: check-host
	$(COMPOSE) start

# Stop and remove project containers and networks (strictly preserves named volumes)
down: check-host
	$(COMPOSE) down

# Inspect service container status
status: check-host
	$(COMPOSE) ps

# View service container logs
logs: check-host
	$(COMPOSE) logs --tail=100

# Non-destructive cleanup: stops and removes project containers and networks
clean: down

# Non-destructive rebuild: stops containers, rebuilds images, and restarts stack.
# Sequentially executes down followed by up, guaranteed even under make -j.
# Strictly preserves database and WordPress persistent named volumes.
re: check-host check-env
	$(COMPOSE) down
	$(COMPOSE) up -d --build

# Destructive cleanup: removes project containers, networks, images, and permanently
# deletes persistent named volumes. Requires explicit confirmation guard.
fclean: check-host
	@if [ "$(CONFIRM_VOLUME_DELETION)" != "yes" ]; then \
		echo "======================================================================" >&2; \
		echo "WARNING: fclean is a destructive operation that permanently removes" >&2; \
		echo "project containers, images, and persistent named volumes (database and" >&2; \
		echo "WordPress data)." >&2; \
		echo "" >&2; \
		echo "To confirm deliberate volume and data deletion, execute:" >&2; \
		echo "  make fclean CONFIRM_VOLUME_DELETION=yes" >&2; \
		echo "======================================================================" >&2; \
		exit 1; \
	fi
	$(COMPOSE) down -v --rmi all

# Safe synchronization of allowlisted source files from Ubuntu to Debian VM.
# Designed to be executed on the Ubuntu host.
sync:
	@./scripts/deploy.sh

deploy: sync

# Run local safety invariant regression suite
test:
	@./tests/test_invariants.sh

# Execution host guard: runtime operations must only target the Debian VM
check-host:
	@if [ "$$(uname -n)" != "inception" ]; then \
		echo "Error: Runtime Makefile targets must execute only inside the Debian VM ('inception')." >&2; \
		echo "Current host is '$$(uname -n)'." >&2; \
		echo "To deploy project files from Ubuntu to Debian, run: make sync" >&2; \
		echo "Then connect via SSH ('ssh inception') and execute make inside Debian." >&2; \
		exit 1; \
	fi

# Ensure srcs/.env exists before attempting build, up, or restart operations
check-env:
	@if [ ! -f "$(ENV_FILE)" ]; then \
		echo "Error: Configuration file '$(ENV_FILE)' not found." >&2; \
		echo "Create it from template: cp $(ENV_EXAMPLE) $(ENV_FILE)" >&2; \
		exit 1; \
	fi

# Guarantee sequential execution across all targets even if invoked with -j
.NOTPARALLEL:

.PHONY: all build up restart stop start down status logs clean re fclean sync deploy test check-host check-env
