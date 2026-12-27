# paperlessngx-local

A local [Paperless-ngx](https://docs.paperless-ngx.com/) installation with Docker Compose, controlled through `make`.

The stack consists of Paperless-ngx, PostgreSQL, Redis, and Gotenberg and Tika for Office documents and e-mails. The web interface and the database are only reachable from your own computer.

- [First run](#first-run)
- [Regular tasks](#regular-tasks)
- [Settings](#settings)
- [Troubleshooting](#troubleshooting)
- [Resources](#resources)

## First run

You need an Ubuntu machine, a user with `sudo` rights and an internet connection. Run the commands one after the other.

### 1. Install make and git

```bash
sudo apt update && sudo apt install -y make git
```

### 2. Clone the repository

```bash
git clone https://github.com/time4oss/paperlessngx-local.git && cd paperlessngx-local
```

Run all further commands in this directory.

### 3. Install Docker and create the settings

```bash
make bootstrap
```

This command

- installs Docker Engine and the compose plugin from Docker's package repository, unless they are already installed,
- makes sure that Docker starts at boot,
- adds your user to the `docker` group, so that you don't need `sudo` for Docker (members of this group effectively have root access to the machine),
- creates the file `.env` with all settings, a random secret key and your Paperless login.

It is safe to run it again: existing settings are kept.

### 4. Log out and back in

This is required once if `make bootstrap` reported that it added you to the `docker` group. If Docker still reports `permission denied` afterwards, restart the computer.

### 5. Check the settings (optional)

```bash
vi .env
```
(or use another text editor, kate, gnome-text-editor or whatever)

Change these before the first start if the defaults don't suit you:

- `BASE_DIR`: where documents and the database are stored
- `PAPERLESS_ADMIN_USER`: default is the local user of the login session - normally no need to change
- `PAPERLESS_ADMIN_PASSWORD`: the password is generated and should work just fine

### 6. Start the stack

```bash
make up-d
```

The first start downloads several images and sets up the database, which can take a few minutes. Follow the progress with `make logs` (Ctrl+C only ends the log output).

### 7. Log in

Show your login:

```bash
grep ADMIN .env
```

Open <http://localhost:8000> and log in with these values.

## Regular tasks

`make` without a target lists all available targets.

### Start, stop and check

| Task | Command | Description |
|---|---|---|
| Start in the background | `make up-d` | Normal way to run the stack; also applies changed settings |
| Start in the foreground | `make up` | Shows the logs; Ctrl+C stops the stack |
| Stop | `make stop` | Keeps the containers |
| Start again after stopping | `make start` | Only works for existing containers |
| Restart | `make restart` | Does not apply changed settings, use `make up-d` for that |
| Remove the containers | `make down` | Documents, database and settings are kept |
| Show the status | `make ps` | Lists the running services |
| Follow the logs | `make logs` | Starts with the last 100 lines per service |

After a reboot, Docker restarts a stack that was started with `make up-d`. It stays off if you stopped it with `make stop` or removed it with `make down`.

Most targets accept a single service with `s=` (`app`, `db`, `broker`, `gotenberg` or `tika`) and extra Docker Compose flags with `args=`:

```bash
make logs s=app
```

```bash
make up-d args="--force-recreate"
```

### Add documents

Upload them in the web interface, or copy them into the `consume` directory in `BASE_DIR`. Paperless imports files from there and then **removes them from the directory**, so copy files instead of moving your only original:

```bash
cp ~/Downloads/invoice.pdf data/consume/
```

### Change the password

```bash
make passwd
```

This changes the password of the user set in `PAPERLESS_ADMIN_USER` and updates `.env`. The stack has to be running. Paperless rejects passwords that are too short (fewer than 8 characters), too common or only digits.

Don't change the password in `.env` or in the web interface: the first has no effect on an existing login, the second leaves an outdated password in `.env`.

### Change a setting

Edit `.env`, then apply the change:

```bash
make up-d
```

Alternatively, change a single setting without an editor and apply it the same way:

```bash
make bootstrap PAPERLESS_OCR_LANGUAGE=deu+eng
```

`KEY=value` with any other target only applies to that one call.

### Back up

#### Back up all documents

Export all documents including their metadata to the `export` directory in `BASE_DIR`:

```bash
docker compose exec app document_exporter ../export
```

Then copy the `export` directory and `.env` to another disk or computer. An export has to be imported with the same Paperless version that created it, so keep `.env`, which contains the version. For restoring, see the [document importer](https://docs.paperless-ngx.com/management-commands/#importer).

#### Back up the entire installation

Just stop the stack with `make stop` and copy the entire application directory (the directory where the `docker-compose.yml` is located).

### Update

1. Create a [backup](#back-up).
2. Read the [release notes](https://github.com/paperless-ngx/paperless-ngx/releases) and change the versions in `.env`, for example `PAPERLESS_VERSION`.
3. Download the new images and restart with them:

```bash
make pull && make up-d
```

Without a changed version, the same command installs the latest updates within the versions set in `.env`, for example a newer 3.4.x of Paperless-ngx.

> [!WARNING]
> Don't just raise `POSTGRES_VERSION` to a new major version (for example from 18 to 19). PostgreSQL can't read the data of an older major version; the database has to be dumped and restored.

To update this repository itself:

```bash
git pull && make up-d
```

An existing `.env` keeps its values, only missing settings are added. New default versions in the `Makefile` therefore have to be copied to `.env` by hand.

### Maintenance

| Task | Command | Description |
|---|---|---|
| Open a shell | `make shell` | In the `app` container; use `s=db` for another service |
| Open the database console | `make psql` | Leave it with `\q` |
| Show the resolved configuration | `make config` | The output contains the password and the secret key |
| Create or complete `.env` | `make env` | Runs automatically before all stack commands |

## Settings

All settings are in `.env`. The file contains secrets and is ignored by git.

| Setting | Default | Description |
|---|---|---|
| `BASE_DIR` | `./data` | Directory for all data except Redis; relative paths must start with `./` or `../` |
| `USERMAP_UID`, `USERMAP_GID` | your user | User and group that Paperless runs as and that own its files |
| `PAPERLESS_OCR_LANGUAGE` | `deu+eng+fra` | Languages for text recognition; `ita` and `spa` are also included |
| `PAPERLESS_SECRET_KEY` | random | Signs sessions; changing it logs everyone out |
| `PAPERLESS_ADMIN_USER` | your user name | Login that is created on the first start |
| `PAPERLESS_ADMIN_PASSWORD` | random, 8 characters | Password of this login, change it with `make passwd` |
| `*_VERSION` | see `Makefile` | Image versions |

`BASE_DIR` contains these directories:

| Directory | Content |
|---|---|
| `app_media` | Documents and thumbnails |
| `app_data` | Search index and other application data |
| `pg_data` | Database |
| `consume` | Inbox for new documents |
| `export` | Target for exports |

If you change `BASE_DIR` later, stop the stack with `make down` and move the directory first. Otherwise Paperless starts empty.

## Troubleshooting

**`permission denied` when connecting to Docker**
Your user isn't in the `docker` group yet in this session. Log out and back in, or restart the computer.

**`required variable ... is missing a value: run make env`**
You ran `docker compose` directly and `.env` is missing or incomplete. Run `make env`.

**`make bootstrap` reports conflicting packages**
Another Docker installation, such as Ubuntu's `docker.io`, is in the way. Run the command from the message to remove it, then `make bootstrap` again.

**`port is already allocated`**
Another program or container uses port 8000 or 29834. Stop it, or change the port in `docker-compose.yml`.

**The web interface doesn't open**
Check with `make ps` that all five services are running and look for errors with `make logs s=app`. The first start takes longer.

**The password from `.env` doesn't work**
The login is only created with an empty database. If your database is older than `.env`, set `PAPERLESS_ADMIN_USER` to the existing user name and run `make passwd`.

**Start from scratch**
This **deletes all documents, the database and the settings**. If you changed `BASE_DIR`, adjust `./data`:

```bash
docker compose down -v && sudo rm -rf ./data .env
```

## Resources

- [Paperless-ngx documentation](https://docs.paperless-ngx.com/)
- [Paperless-ngx configuration options](https://docs.paperless-ngx.com/configuration/)
- [Docker Engine on Ubuntu](https://docs.docker.com/engine/install/ubuntu/)
