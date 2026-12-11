#!/usr/bin/env bash
# Standalone installer for the native Rust server on macOS and Linux.
# Install logic lives in `aivengers setup`; this script checks the bootstrap and hands over to it.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  bash install-server-rust.sh --bootstrap /path/to/aivengers --bootstrap-sha256 SHA256
      [--tag aivengers-vX.Y.Z] [--with-docker | --install-docker] [--with-honcho] [--adopt-data]
  bash install-server-rust.sh (--check | --update) [--tag aivengers-vX.Y.Z]

Downloads use `gh auth token` (sign in with gh), or AIVENGERS_RELEASE_TOKEN_FILE if set
(a readable token file with Contents: read on the repository).
AIVENGERS_HOME defaults to ~/Library/Application Support/Aivengers on macOS and ~/Aivengers on Linux.
AIVENGERS_PORT defaults to 45180. Later invocations reuse the installed port.
The bootstrap must be an executable for this OS and CPU with a trusted SHA-256.
See `aivengers setup` in docs/install-server-rust.md for the install options.
EOF
}

die() { printf '%s Error: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; exit 1; }

action=setup
bootstrap=
bootstrap_sha256=
args=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --bootstrap|--bootstrap-sha256|--tag)
      [ "$#" -ge 2 ] && [ -n "$2" ] && [[ "$2" != --* ]] || die "$1 needs a value"
      case "$1" in
        --bootstrap) bootstrap=$2 ;;
        --bootstrap-sha256) bootstrap_sha256=$2 ;;
        --tag) args+=(--tag "$2") ;;
      esac
      shift ;;
    --check|--update)
      [ "$action" = setup ] || die "Choose either --check or --update"
      action=${1#--} ;;
    -h|--help) usage; exit 0 ;;
    *) args+=("$1") ;;
  esac
  shift
done

# The token file is optional: without it the updater reads `gh auth token` on every download.
if [ -n "${AIVENGERS_RELEASE_TOKEN_FILE:-}" ]; then
  case $AIVENGERS_RELEASE_TOKEN_FILE in /*) ;; *) die "Set AIVENGERS_RELEASE_TOKEN_FILE to an absolute path" ;; esac
  [ -f "$AIVENGERS_RELEASE_TOKEN_FILE" ] && [ -r "$AIVENGERS_RELEASE_TOKEN_FILE" ] && [ -s "$AIVENGERS_RELEASE_TOKEN_FILE" ] ||
    die "The release token file must be a readable, non-empty file"
  export AIVENGERS_RELEASE_TOKEN_FILE
fi

if [ "$action" != setup ]; then
  [ -z "$bootstrap$bootstrap_sha256" ] || die "Bootstrap flags are only used for a fresh install"
  if [ "$(uname -s)" = Darwin ]; then home=${AIVENGERS_HOME:-$HOME/Library/Application Support/Aivengers}
  else home=${AIVENGERS_HOME:-$HOME/Aivengers}; fi
  [ -L "$home/current" ] && [ -x "$home/current/aivengers" ] || die "No managed installation was found in $home"
  export AIVENGERS_HOME=$home
  # Apply also recovers an interrupted switch before checking the remote release.
  if [ "$action" = update ]; then
    "$home/current/aivengers" update apply "${args[@]+"${args[@]}"}"
    # macOS: a release with the server bundle moves the LaunchAgent to the .app bundles once (no-op when already moved).
    if [ "$(uname -s)" = Darwin ] && [ -d "$home/current/Aivengers Server.app" ]; then
      exec "$home/current/aivengers" service install --migrate
    fi
    exit 0
  fi
  exec "$home/current/aivengers" update check "${args[@]+"${args[@]}"}"
fi

[ -n "$bootstrap" ] && [ -f "$bootstrap" ] && [ -x "$bootstrap" ] ||
  die "Supply a verified native executable with --bootstrap"
[[ "$bootstrap_sha256" =~ ^[0-9a-f]{64}$ ]] || die "Supply the trusted lowercase SHA-256 with --bootstrap-sha256"
if command -v sha256sum >/dev/null 2>&1; then actual=$(sha256sum <"$bootstrap" | cut -d' ' -f1)
else actual=$(shasum -a 256 <"$bootstrap" | cut -d' ' -f1); fi
[ "$actual" = "$bootstrap_sha256" ] || die "Bootstrap SHA-256 mismatch"
exec "$bootstrap" setup "${args[@]+"${args[@]}"}"
