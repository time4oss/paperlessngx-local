# Paperless-ngx, standalone local stack
#
# Optional variables:
#   s=<service>     limit a target to one service, e.g. make logs s=app
#   args="<flags>"  extra flags for docker compose, e.g. make up args="--force-recreate"
#
# Settings are in .env. It is created on the first run; later runs only add missing
# settings. "make bootstrap KEY=value" changes a setting in .env permanently.

SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.ONESHELL:
.DEFAULT_GOAL := help

COMPOSE := docker compose
s ?=
args ?=

# The calling user, also when make is called with sudo
HOST_USER := $(or $(SUDO_USER),$(shell id -un))
HOST_UID := $(or $(SUDO_UID),$(shell id -u))
HOST_GID := $(or $(SUDO_GID),$(shell id -g))

.NOTPARALLEL:
.PHONY: help bootstrap install-docker env up up-d down stop start restart ps logs pull config shell psql passwd

# Shell functions to check a value and to write it to .env
define ENV_FUNCTIONS
check_value() {
  if [[ "$$2" == *"'"* || "$$2" == *\\ ]]; then
    echo "$$1 must not contain single quotes or end with a backslash." >&2
    exit 1
  fi
}
write_env() {
  local key="$$1" value="$$2" comment="$${3:-}" line new
  line="$$key=$$value"
  [[ "$$value" =~ ^[A-Za-z0-9._/+:@-]+$$ ]] || line="$$key='$$value'"
  if grep -q "^$$key=" .env; then
    new="$$(KEY="$$key" LINE="$$line" awk 'index($$0, ENVIRON["KEY"] "=") == 1 {print ENVIRON["LINE"]; next} {print}' .env)"
    printf '%s\n' "$$new" > .env
  else
    printf '\n# %s\n%s\n' "$$comment" "$$line" >> .env
  fi
  echo ".env: $$key set."
}
endef

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

bootstrap: REPLACE := 1
bootstrap: install-docker env ## Install Docker with compose plugin (Ubuntu, uses sudo) and create .env
	@$(COMPOSE) config --quiet
	echo "Requirements installed, compose file is valid. The Paperless login is in .env."

install-docker:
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
	user="$(HOST_USER)"
	if [ "$$user" != "root" ] && ! id -nG "$$user" | grep -qw docker; then
	  sudo usermod -aG docker "$$user"
	  echo "Added $$user to the docker group. Log out and back in before running 'make up'."
	fi

env: ## Create .env or add missing settings to it
	@$(ENV_FUNCTIONS)
	random() { head -c 4096 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c "1-$$1"; }
	# setting KEY DEFAULT COMMENT: a value passed to make wins over the default.
	# Existing values are only replaced by bootstrap, and only by a value passed to make.
	setting() {
	  local key="$$1" given="$${!1:-}" value
	  if grep -qE "^$$key=['\"]?[^'\"[:space:]]" .env && { [ -z "$(REPLACE)" ] || [ -z "$$given" ]; }; then
	    return
	  fi
	  value="$${given:-$$2}"
	  check_value "$$key" "$$value"
	  write_env "$$key" "$$value" "$$3"
	}
	[ -e .env ] || (umask 077; echo "# Local settings, created by the Makefile, not tracked in git" > .env)
	chmod 600 .env
	uid="$(HOST_UID)" gid="$(HOST_GID)"
	if [ "$$uid" = 0 ]; then uid=1000 gid=1000; fi
	setting BASE_DIR ./data "Base directory for all data except redis_data; relative paths must start with ./ or ../"
	setting USERMAP_UID "$$uid" "User ID that Paperless runs as"
	setting USERMAP_GID "$$gid" "Group ID that Paperless runs as"
	setting PAPERLESS_OCR_LANGUAGE deu+eng+fra "OCR languages joined with +; included in the image: deu, eng, fra, ita, spa"
	setting PAPERLESS_SECRET_KEY "$$(random 64)" "Signs sessions and tokens"
	setting PAPERLESS_ADMIN_USER "$(HOST_USER)" "Login, only used when Paperless starts with an empty database"
	setting PAPERLESS_ADMIN_PASSWORD "$$(random 8)" "Password for the login; change it with: make passwd"
	setting PAPERLESS_VERSION 3.4 "Image version of Paperless-ngx"
	setting REDIS_VERSION 8 "Image version of Redis"
	setting POSTGRES_VERSION 18 "Image version of Postgres; a new major version needs a dump and restore"
	setting GOTENBERG_VERSION 8.26 "Image version of Gotenberg"
	setting TIKA_VERSION 3.3.3.0 "Image version of Tika"
	if [ -n "$(SUDO_UID)" ]; then
	  chown "$(SUDO_UID):$(SUDO_GID)" .env
	fi

up: env ## Start in the foreground (Ctrl+C stops it, no restart after reboot)
	$(COMPOSE) up $(args) $(s)

up-d: env ## Start in the background (restarts after a reboot)
	$(COMPOSE) up -d $(args) $(s)

down: env ## Stop and remove the containers (data is kept)
	$(COMPOSE) down $(args) $(s)

stop: env ## Stop the containers without removing them
	$(COMPOSE) stop $(args) $(s)

start: env ## Start stopped containers again
	$(COMPOSE) start $(args) $(s)

restart: env ## Restart containers (use up-d to apply changed settings)
	$(COMPOSE) restart $(args) $(s)

ps: env ## Show container status
	$(COMPOSE) ps $(args) $(s)

logs: env ## Follow the logs
	$(COMPOSE) logs -f --tail=100 $(args) $(s)

pull: env ## Pull the image versions set in .env
	$(COMPOSE) pull $(args) $(s)

config: env ## Show the resolved compose configuration
	$(COMPOSE) config $(args) $(s)

shell: env ## Open a shell in a container (default: app)
	$(COMPOSE) exec $(args) $(or $(s),app) bash

psql: env ## Open psql on the Paperless database
	$(COMPOSE) exec $(args) db psql -U paperless paperless

passwd: env ## Change the password of the Paperless user in .env
	@$(ENV_FUNCTIONS)
	user="$$(sed -nE "s/^PAPERLESS_ADMIN_USER=['\"]?([^'\"]*)['\"]?[[:space:]]*$$/\1/p" .env)"
	if [ ! -w .env ]; then
	  echo ".env is not writable, nothing changed." >&2
	  exit 1
	fi
	if [ -z "$$($(COMPOSE) ps -q --status running app)" ]; then
	  echo "Paperless is not running, start it first: make up-d" >&2
	  exit 1
	fi
	read -rsp "New password for $$user: " password; echo
	read -rsp "Repeat: " repeat; echo
	if [ -z "$$password" ] || [ "$$password" != "$$repeat" ]; then
	  echo "The passwords are empty or do not match, nothing changed." >&2
	  exit 1
	fi
	check_value "The password" "$$password"
	# changepassword asks twice and allows three attempts; answer all of them so that
	# it ends with its own error message if Django rejects the password
	answers="$$(for i in 1 2 3 4 5 6; do printf '%s\n' "$$password"; done)"
	if ! $(COMPOSE) exec -T -u paperless app python3 -W ignore manage.py changepassword "$$user" 2>&1 <<< "$$answers" \
	  | awk '{gsub(/Password( \(again\))?: /, "")} NF && !/may be echoed/ && !seen[$$0]++'; then
	  echo "Password not changed, .env is unchanged. The user must match PAPERLESS_ADMIN_USER in .env." >&2
	  exit 1
	fi
	write_env PAPERLESS_ADMIN_PASSWORD "$$password"
