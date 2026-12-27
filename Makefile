# Paperless-ngx, standalone local stack
#
# Optional variables:
#   s=<service>     limit a target to one service, e.g. make logs s=app
#   args="<flags>"  extra flags for docker compose, e.g. make up args="--force-recreate"

SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.ONESHELL:
.DEFAULT_GOAL := help

COMPOSE := docker compose
s ?=
args ?=

# Run Paperless as the current user, also when make is called with sudo.
# Overrides docker-compose.env; as plain root the values from that file apply.
HOST_UID := $(or $(SUDO_UID),$(shell id -u))
HOST_GID := $(or $(SUDO_GID),$(shell id -g))
ifneq ($(HOST_UID),0)
export USERMAP_UID ?= $(HOST_UID)
export USERMAP_GID ?= $(HOST_GID)
endif

.PHONY: help bootstrap up up-d down stop start restart ps logs pull config shell psql

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

bootstrap: ## Install Docker Engine and the compose plugin (Ubuntu, uses sudo)
	@. /etc/os-release
	if [ "$$ID" != "ubuntu" ]; then
	  echo "bootstrap supports Ubuntu only (found: $$ID)" >&2
	  exit 1
	fi
	if docker compose version >/dev/null 2>&1; then
	  echo "Docker with compose plugin is already installed, skipping installation."
	else
	  conflicts=""
	  for p in docker.io docker-compose docker-compose-v2 docker-doc podman-docker containerd runc; do
	    if dpkg-query -W -f='$${Status}' "$$p" 2>/dev/null | grep -q "^install ok installed"; then
	      conflicts="$$conflicts $$p"
	    fi
	  done
	  if [ -n "$$conflicts" ]; then
	    echo "These packages conflict with Docker's own packages:$$conflicts" >&2
	    echo "Remove them first, then run bootstrap again: sudo apt-get remove$$conflicts" >&2
	    exit 1
	  fi
	  sudo apt-get update
	  sudo apt-get install -y ca-certificates curl
	  sudo install -m 0755 -d /etc/apt/keyrings
	  sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
	  sudo chmod a+r /etc/apt/keyrings/docker.asc
	  echo "deb [arch=$$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $${UBUNTU_CODENAME:-$$VERSION_CODENAME} stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
	  sudo apt-get update
	  sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
	fi
	# Docker has to start at boot, otherwise the restart policies have no effect
	if systemctl is-enabled --quiet docker 2>/dev/null; then
	  echo "Docker already starts at boot."
	elif systemctl cat docker.service >/dev/null 2>&1; then
	  sudo systemctl enable --now docker
	else
	  echo "Warning: no docker.service found, make sure that Docker starts at boot." >&2
	fi
	user="$${SUDO_USER:-$$(id -un)}"
	if [ "$$user" != "root" ] && ! id -nG "$$user" | grep -qw docker; then
	  sudo usermod -aG docker "$$user"
	  echo "Added $$user to the docker group. Log out and back in before running 'make up'."
	fi
	$(COMPOSE) config --quiet
	echo "Requirements installed, compose files are valid."

up: ## Start in the foreground (Ctrl+C stops it, no restart after reboot)
	$(COMPOSE) up $(args) $(s)

up-d: ## Start in the background (restarts after a reboot)
	$(COMPOSE) up -d $(args) $(s)

down: ## Stop and remove the containers (data is kept)
	$(COMPOSE) down $(args) $(s)

stop: ## Stop the containers without removing them
	$(COMPOSE) stop $(args) $(s)

start: ## Start stopped containers again
	$(COMPOSE) start $(args) $(s)

restart: ## Restart containers (use up-d to apply changed settings)
	$(COMPOSE) restart $(args) $(s)

ps: ## Show container status
	$(COMPOSE) ps $(args) $(s)

logs: ## Follow the logs
	$(COMPOSE) logs -f --tail=100 $(args) $(s)

pull: ## Pull the image versions set in docker-compose.env
	$(COMPOSE) pull $(args) $(s)

config: ## Show the resolved compose configuration
	$(COMPOSE) config $(args) $(s)

shell: ## Open a shell in a container (default: app)
	$(COMPOSE) exec $(args) $(or $(s),app) bash

psql: ## Open psql on the Paperless database
	$(COMPOSE) exec $(args) db psql -U paperless paperless
