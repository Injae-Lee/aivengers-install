#!/usr/bin/env bash
# Standalone installer for the native Rust server on macOS and Linux.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  bash install-server-rust.sh --bootstrap /path/to/aivengers --bootstrap-sha256 SHA256
      [--tag aivengers-vX.Y.Z] [--with-docker | --install-docker] [--with-honcho] [--adopt-data]
  bash install-server-rust.sh (--check | --update) [--tag aivengers-vX.Y.Z]

Set AIVENGERS_HOME and AIVENGERS_RELEASE_TOKEN_FILE to absolute paths.
AIVENGERS_PORT defaults to 45180. Later invocations reuse the installed port.
The bootstrap must be an executable for this OS and CPU with a trusted SHA-256.
Docker is optional. --with-docker uses the account's existing Docker context.
--install-docker can install and start Docker/Colima if it is unavailable.
--with-honcho uses the existing Docker context and starts Honcho on loopback.
Set AIVENGERS_CA_FILE to an absolute PEM path to override the exported host CA.
--adopt-data runs the native server on existing server data in AIVENGERS_HOME (for example
the docker server's data folder). Stop the other server first. The installer only checks the
database; the server applies this release's pending migrations on first start, after a copy
of the database is kept in data/pre-native-backup.
EOF
}

say() { printf '%s\n' "$*"; }
warn() { printf 'Warning: %s\n' "$*" >&2; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

action=install
bootstrap=
bootstrap_sha256=
tag=
docker=off
honcho=0
adopt=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --bootstrap|--bootstrap-sha256|--tag)
      [ "$#" -ge 2 ] && [ -n "$2" ] && [[ "$2" != --* ]] || die "$1 needs a value"
      case "$1" in
        --bootstrap) bootstrap=$2 ;;
        --bootstrap-sha256) bootstrap_sha256=$2 ;;
        --tag) tag=$2 ;;
      esac
      shift ;;
    --check|--update)
      [ "$action" = install ] || die "Choose either --check or --update"
      action=${1#--} ;;
    --with-docker) [ "$docker" = install ] || docker=use ;;
    --install-docker) docker=install ;;
    --with-honcho) honcho=1 ;;
    --adopt-data) adopt=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option $1 (see --help)" ;;
  esac
  shift
done

if [ -n "$tag" ] && [ "$tag" != aivengers-main ]; then
  tag_version='^aivengers-v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
  [[ "$tag" =~ $tag_version ]] || die "Use aivengers-main or aivengers-vX.Y.Z as the tag"
fi

platform=$(uname -s)
case "$platform/$(uname -m)" in
  Darwin/arm64|Darwin/x86_64|Linux/aarch64|Linux/x86_64) ;;
  *) die "Unsupported platform. A matching native Rust server bundle is required" ;;
esac
[ "$EUID" -ne 0 ] || die "Run this installer as the account that will run the user service"
case ${AIVENGERS_SUPERVISOR:-none} in none|launchd) ;; *) die "Use a separate home for the native service" ;; esac
[ -z "${AIVENGERS_MAC_HOME:-}" ] || [ "$AIVENGERS_MAC_HOME" = "$HOME" ] ||
  die "AIVENGERS_MAC_HOME must match the native service account home"
case ${AIVENGERS_HOME:-} in /*) ;; *) die "Set AIVENGERS_HOME to an absolute path" ;; esac
case ${AIVENGERS_RELEASE_TOKEN_FILE:-} in /*) ;; *) die "Set AIVENGERS_RELEASE_TOKEN_FILE to an absolute path" ;; esac
[ -f "$AIVENGERS_RELEASE_TOKEN_FILE" ] && [ -r "$AIVENGERS_RELEASE_TOKEN_FILE" ] && [ -s "$AIVENGERS_RELEASE_TOKEN_FILE" ] ||
  die "The release token file must be a readable, non-empty file"

tag_args=()
[ -z "$tag" ] || tag_args=(--tag "$tag")
# Keep lookup consistent between the installer and its GUI/user service.
if [ "$platform" = Darwin ]; then
  PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
  unit_dir="$HOME/Library/LaunchAgents"
  unit="$unit_dir/com.aivengers.server.plist"
else
  config_dir=${XDG_CONFIG_HOME:-$HOME/.config}
  [[ "$config_dir" = /* ]] || die "XDG_CONFIG_HOME must be an absolute path"
  unit_dir="$config_dir/systemd/user"
  unit="$unit_dir/aivengers.service"
fi
export PATH

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum <"$1"
  else shasum -a 256 <"$1"
  fi | cut -d' ' -f1
}

if [ "$action" = install ]; then
  [ ! -L "$AIVENGERS_HOME" ] || die "Choose the actual installation home instead of a symlink"
  mkdir -p "$AIVENGERS_HOME"
fi
AIVENGERS_HOME=$(cd "$AIVENGERS_HOME" && pwd -P) || die "Installation home was not found"
[ "$AIVENGERS_HOME" != / ] || die "Choose a dedicated installation home"
export AIVENGERS_HOME AIVENGERS_RELEASE_TOKEN_FILE
current="$AIVENGERS_HOME/current"
receipt="$current/.aivengers-release.json"
settings="$AIVENGERS_HOME/.native-installer"

# A different update port/bind would make the updater check the wrong service.
requested_port=${AIVENGERS_PORT:-}
requested_bind=${AIVENGERS_BIND:-}
installed_port=
installed_bind=
initial_tag=
if [ -e "$settings" ] || [ -L "$settings" ]; then
  [ -f "$settings" ] && [ ! -L "$settings" ] &&
    IFS=' ' read -r installed_port installed_bind initial_tag <"$settings" ||
    die "Could not read installation settings"
  [[ "$installed_port" =~ ^[0-9]{1,5}$ ]] && [ -n "$installed_bind" ] && [ -n "$initial_tag" ] ||
    die "Invalid installation settings"
fi
AIVENGERS_PORT=${requested_port:-${installed_port:-45180}}
AIVENGERS_BIND=${requested_bind:-${installed_bind:-127.0.0.1}}
[[ "$AIVENGERS_PORT" =~ ^[0-9]{1,5}$ ]] || die "AIVENGERS_PORT must be between 1 and 65535"
AIVENGERS_PORT=$((10#$AIVENGERS_PORT))
[ "$AIVENGERS_PORT" -ge 1 ] && [ "$AIVENGERS_PORT" -le 65535 ] ||
  die "AIVENGERS_PORT must be between 1 and 65535"
case "$AIVENGERS_BIND" in
  localhost|::1|'[::1]') ;;
  127.*) [[ "$AIVENGERS_BIND" =~ ^127(\.[0-9]{1,3}){3}$ ]] || die "Invalid AIVENGERS_BIND" ;;
  *) die "AIVENGERS_BIND must be a loopback address" ;;
esac
[ -z "$installed_port" ] || [ "$AIVENGERS_PORT" = "$installed_port" ] ||
  die "This installation uses port $installed_port"
[ -z "$installed_bind" ] || [ "$AIVENGERS_BIND" = "$installed_bind" ] ||
  die "This installation uses bind address $installed_bind"
export AIVENGERS_PORT AIVENGERS_BIND

if [ "$action" != install ]; then
  [ -z "$bootstrap$bootstrap_sha256" ] && [ "$docker" = off ] && [ "$honcho" = 0 ] && [ "$adopt" = 0 ] ||
    die "Bootstrap and optional component flags are only used for a fresh install"
  [ -L "$current" ] && [ -f "$receipt" ] && [ -x "$current/aivengers" ] ||
    die "No managed installation was found"
  if [ "$action" = update ]; then
    [ -f "$unit" ] || die "Register the native service before updating"
    [ -n "$installed_port" ] || [ -n "$requested_port" ] ||
      die "Set the registered service's port explicitly for installations created outside this installer"
    # Apply also recovers an interrupted switch before checking the remote release.
    exec "$current/aivengers" update apply "${tag_args[@]+"${tag_args[@]}"}"
  fi
  exec "$current/aivengers" update check "${tag_args[@]+"${tag_args[@]}"}"
fi

ensure_service_slot() {
  [ ! -e "$unit" ] && [ ! -L "$unit" ] ||
    die "A service registration already exists at $unit. Use --update for an existing installation"
  if [ "$platform" = Darwin ]; then
    local domain="gui/$(id -u)"
    launchctl print "$domain" >/dev/null 2>&1 || die "Run inside a logged-in macOS GUI session"
    if launchctl print "$domain/com.aivengers.server" >/dev/null 2>&1; then
      die "A service already uses com.aivengers.server in this account"
    fi
  else
    local load
    load=$(systemctl --user show --property=LoadState --value aivengers.service) || true
    [ -n "$load" ] || die "A working systemd user session is required"
    [ "$load" = not-found ] || die "A systemd service already uses aivengers.service in this account"
  fi
}

install_package() {
  if [ "$platform" = Darwin ] && command -v brew >/dev/null 2>&1; then
    brew install "$@"
  elif [ "$platform" = Linux ] && command -v apt-get >/dev/null 2>&1; then
    sudo apt-get install "$@"
  elif [ "$platform" = Linux ] && command -v dnf >/dev/null 2>&1 && [ "$1" = ripgrep ]; then
    sudo dnf install ripgrep
  else
    die "Install $* with your system package manager and rerun"
  fi
}

# The native user service runs with the account's saved Docker context.
docker_cli() { (unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG; docker "$@"); }

prepare_docker() {
  if [ "$honcho" = 1 ] && [ "$docker" = off ]; then docker=use; fi
  if [ "$docker" = off ]; then
    if docker_cli info >/dev/null 2>&1; then say "Docker detected. Use --with-docker to enable bot computers"; fi
    export AIVENGERS_COMPUTERS=off
    return
  fi
  if ! docker_cli info >/dev/null 2>&1 && [ "$docker" = install ]; then
    if [ "$platform" = Darwin ]; then
      install_package docker colima docker-compose
      brew services start colima
      say "Waiting for Colima to start"
      local attempt
      for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if docker_cli info >/dev/null 2>&1; then break; fi
        sleep 3
      done
    else
      install_package docker.io
      sudo systemctl enable --now docker
    fi
  fi
  docker_cli info >/dev/null 2>&1 ||
    die "Docker is unavailable in the account's default context. Start it and verify docker info as this user"
  if [ "$honcho" = 1 ]; then
    docker_cli compose version >/dev/null 2>&1 || die "Honcho needs Docker Compose v2"
  fi
  export AIVENGERS_COMPUTERS=on
}

ensure_ca() {
  local helper="$current/scripts/export-host-ca.sh"
  if [ -f "$helper" ]; then
    sh "$helper"
  elif [ "$docker" != off ] || [ -n "${AIVENGERS_CA_FILE:-}" ]; then
    die "This release lacks the host CA helper required for the selected options"
  fi
}

start_honcho() {
  [ "$honcho" = 1 ] || return 0
  local helper="$current/scripts/honcho-auto.sh" env_file="$AIVENGERS_HOME/native-honcho.env"
  [ -f "$helper" ] || die "This release does not include Honcho support files"
  # The existing helper stores the resulting URL and connection status. The Rust server reads that state.
  if [ ! -e "$env_file" ]; then (umask 077; set -C; : >"$env_file"); fi
  (unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG
    AIV_ENV_FILE="$env_file" AIV_PROJECT=aivengers-native AIV_HONCHO_NETWORK=loopback \
      sh "$helper" ensure) || warn "Honcho setup failed. See $AIVENGERS_HOME/data/honcho/auto-up.log"
}

wait_for_health() {
  local commit host reported attempt=0 attempts=15
  # Adopted data can start slower: a lock left by a container server is watched for 30 seconds,
  # and pending migrations run before the server listens.
  [ "$adopt" = 0 ] || attempts=60
  commit=$(sed -n 's/.*"commit"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*/\1/p' "$receipt")
  [ "${#commit}" = 40 ] || die "Installed release receipt has no commit"
  host=$AIVENGERS_BIND
  case "$host" in \[*\]) ;; *:*) host="[$host]" ;; esac
  while [ "$attempt" -lt "$attempts" ]; do
    attempt=$((attempt + 1))
    reported=$(curl --noproxy '*' --silent --fail --max-time 2 -D - -o /dev/null "http://$host:$AIVENGERS_PORT/api/auth/me" |
      awk 'tolower($1) == "x-aivengers-release-commit:" { sub(/\r$/, "", $2); print $2 }') || reported=
    if [ "$reported" = "$commit" ]; then
      say "Service ready at http://$host:$AIVENGERS_PORT ($commit)"
      return
    fi
    sleep 2
  done
  die "The registered service did not report commit $commit on port $AIVENGERS_PORT. Check service status and $AIVENGERS_HOME/logs"
}

# A running server refreshes data/server.lock every 10 seconds (both the docker and the native server).
data_in_use() {
  local lock="$AIVENGERS_HOME/data/server.lock"
  [ -f "$lock" ] && [ -n "$(find "$lock" -mmin -1 2>/dev/null)" ]
}

# Keep the pre-adoption database once, before the native server migrates it.
backup_adopted_db() {
  local db="$AIVENGERS_HOME/data/aivengers.db" dest="$AIVENGERS_HOME/data/pre-native-backup" f
  if [ -e "$dest" ]; then
    say "Keeping the earlier database copy in $dest"
    return
  fi
  ! data_in_use || die "Another server started using $AIVENGERS_HOME/data. Stop it and rerun"
  rm -rf "$dest.partial"
  (umask 077; mkdir "$dest.partial")
  for f in "$db" "$db-wal" "$db-shm"; do
    [ ! -f "$f" ] || cp -p "$f" "$dest.partial/"
  done
  mv "$dest.partial" "$dest"
  say "Saved a copy of the database before migration in $dest"
}

# Only migrations change the adopted data, so the previous server can reopen it when it knows them.
check_adopted_db() {
  local rc=0 report
  report=$("$current/aivengers" db status) || rc=$?
  case "$rc" in
    0) say "Existing database matches this release: $report" ;;
    3)
      say "This release applies database migrations on first start: $report"
      warn "Returning to the previous server afterwards needs a build that includes these migrations, or the copy in data/pre-native-backup"
      backup_adopted_db ;;
    *) die "The existing database does not match this release${report:+ ($report)}. Install a release that includes its migrations" ;;
  esac
}

[ ! -e "$AIVENGERS_HOME/.aivengers-moved" ] ||
  die "The data in this home was moved elsewhere (.aivengers-moved). Use the new location as AIVENGERS_HOME"
if [ "$adopt" = 1 ]; then
  [ -f "$AIVENGERS_HOME/data/aivengers.db" ] || die "No server database to adopt at $AIVENGERS_HOME/data/aivengers.db"
  ! data_in_use || die "Another server is using $AIVENGERS_HOME/data (data/server.lock is being refreshed). Stop it and rerun"
  say "Adopting existing server data in $AIVENGERS_HOME"
elif [ -e "$AIVENGERS_HOME/.aivengers-docker" ] || [ -e "$AIVENGERS_HOME/data/aivengers.db" ]; then
  die "Choose a fresh home, or pass --adopt-data to run the native server on this existing server data"
fi
case ${AIVENGERS_CA_FILE:-} in
  "") ;;
  /*) [ -f "$AIVENGERS_CA_FILE" ] && [ -r "$AIVENGERS_CA_FILE" ] || die "Cannot read AIVENGERS_CA_FILE" ;;
  *) die "AIVENGERS_CA_FILE must be an absolute PEM path" ;;
esac
command -v curl >/dev/null 2>&1 || die "Install curl for the service health check"

mkdir -p "$unit_dir"
install_lock="$unit_dir/.aivengers-native-install.lock"
mkdir "$install_lock" 2>/dev/null || die "Another install holds $install_lock"
trap 'rmdir "$install_lock"' EXIT
trap 'exit 1' HUP INT TERM
ensure_service_slot

if [ -z "$initial_tag" ]; then
  [ ! -e "$current" ] && [ ! -L "$current" ] || die "Installation home already contains current"
else
  [ "${tag:-aivengers-main}" = "$initial_tag" ] || die "Resume with the original tag $initial_tag"
fi

if [ ! -L "$current" ]; then
  [ -n "$bootstrap" ] && [ -f "$bootstrap" ] && [ -x "$bootstrap" ] ||
    die "Supply a verified native executable with --bootstrap"
  [[ "$bootstrap" = /* ]] || bootstrap="$PWD/$bootstrap"
  [[ "$bootstrap_sha256" =~ ^[0-9a-f]{64}$ ]] || die "Supply the trusted lowercase SHA-256 with --bootstrap-sha256"
  [ "$(sha256_of "$bootstrap")" = "$bootstrap_sha256" ] || die "Bootstrap SHA-256 mismatch"
  if [ -z "$initial_tag" ]; then
    (umask 077; set -C; printf '%s %s %s\n' "$AIVENGERS_PORT" "$AIVENGERS_BIND" "${tag:-aivengers-main}" >"$settings")
  fi
  "$bootstrap" update install "${tag_args[@]+"${tag_args[@]}"}"
fi
[ -L "$current" ] && [ -f "$receipt" ] && [ -x "$current/aivengers" ] ||
  die "The updater did not stage a runnable release"
[ "$adopt" = 0 ] || check_adopted_db

if ! command -v rg >/dev/null 2>&1; then install_package ripgrep; fi
command -v rg >/dev/null 2>&1 || die "Install ripgrep and make rg available on PATH"
"$current/aivengers" claude-cli install
prepare_docker
ensure_ca
start_honcho
"$current/aivengers" service install
wait_for_health
say "Sign in to Claude from provider setup as needed. Configure Slack in Settings if you use it."
