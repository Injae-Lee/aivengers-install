#!/usr/bin/env bash
# Aivengers 서버 한 줄 설치 입구(공개). 스크립트만 두고 바이너리는 두지 않는다.
#
#   curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | bash -s -- --tag aivengers-v0.4.0
#
# 하는 일: 플랫폼 확인 → gh 준비(있으면 그대로, Mac에 없으면 공식 릴리스를 해시 확인해 ~/.aivengers/runtime/gh에)
# → gh 로그인·저장소 접근 확인(초대가 와 있으면 수락) → 비공개 릴리스 manifest.json에서 이 컴퓨터 묶음을 받아 sha256 확인
# → 묶음 안 `aivengers`로 `aivengers setup`(판 받기·rg·Claude CLI·서비스 등록·헬스는 setup이 함).
# 받기 토큰은 파일로 남기지 않는다: 서버 업데이터가 받을 때마다 `gh auth token`을 읽는다.
# 옵션: --tag <aivengers-main|aivengers-vX.Y.Z>(기본 aivengers-main). 나머지 인자는 setup에 그대로 넘긴다.
# 터미널 없이(에이전트가) 돌릴 때는 AIVENGERS_NO_TTY=1: gh 로그인 코드 줄을 찍고 승인을 기다린다.
#
# 함수 안에서만 실행한다: 내려받기가 중간에 끊겨도 반쯤 받은 스크립트가 돌지 않게 마지막 줄에서 main을 부른다.
set -euo pipefail

REPO_SLUG="Injae-Lee/Aivengers"
# install.sh와 같은 gh 판·해시. 바뀌면 함께 고친다.
GH_VERSION="2.103.3"
GH_SHA256="d700207eae9ae98fe2b89535c2c087c07823d4628c56364695a5a07ef311c062"
STATE_DIR="${AIVENGERS_STATE_DIR:-$HOME/.aivengers}"
RUNTIME_DIR="$STATE_DIR/runtime"

TAG=aivengers-main
TAG_GIVEN=0
SETUP_ARGS=()
GH_BIN=""
TARGET=""
TMP=""

say() { printf '==> %s\n' "$*"; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }
sha256_of() { if has shasum; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

have_tty() {
  [ "${AIVENGERS_NO_TTY:-}" != 1 ] || return 1
  [ -r /dev/tty ] && [ -w /dev/tty ] && { : </dev/tty; } 2>/dev/null
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --tag) [ $# -ge 2 ] || die "--tag needs a value"; TAG="$2"; TAG_GIVEN=1; shift 2 ;;
      --tag=*) TAG="${1#*=}"; TAG_GIVEN=1; shift ;;
      -h|--help) sed -n '2,13p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null | sed 's/^# \{0,1\}//' || true; exit 0 ;;
      *) SETUP_ARGS+=("$1"); shift ;;
    esac
  done
  [ "$TAG" = aivengers-main ] || printf '%s' "$TAG" | grep -Eq '^aivengers-v[0-9]+\.[0-9]+\.[0-9]+$' ||
    die "Use aivengers-main or aivengers-vX.Y.Z as the tag"
}

# 시험(AIVENGERS_INSTALL_SKIP_PLATFORM=1)은 AIV_TARGET으로 트리플을 준다.
pick_target() {
  if [ "${AIVENGERS_INSTALL_SKIP_PLATFORM:-}" = 1 ]; then TARGET="${AIV_TARGET:-aarch64-apple-darwin}"; return 0; fi
  case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) TARGET=aarch64-apple-darwin ;;
    Linux/x86_64) TARGET=x86_64-unknown-linux-gnu ;;
    *) die "Unsupported platform $(uname -s)/$(uname -m). Apple Silicon Macs and x86_64 Linux are supported" ;;
  esac
  [ "$(id -u)" -ne 0 ] || die "Run this as the account that will run the server, not root"
}

ensure_gh() {
  if has gh; then GH_BIN=$(command -v gh)
  elif [ -x /opt/homebrew/bin/gh ]; then GH_BIN=/opt/homebrew/bin/gh
  elif [ -x "$RUNTIME_DIR/gh/bin/gh" ]; then GH_BIN="$RUNTIME_DIR/gh/bin/gh"
  elif [ "$TARGET" = aarch64-apple-darwin ]; then
    say "Downloading gh $GH_VERSION to $RUNTIME_DIR/gh"
    local tmp; tmp=$(mktemp -d)
    curl -fsSL --retry 3 "https://github.com/cli/cli/releases/download/v$GH_VERSION/gh_${GH_VERSION}_macOS_arm64.zip" -o "$tmp/gh.zip" ||
      { rm -rf "$tmp"; die "Could not download gh"; }
    [ "$(sha256_of "$tmp/gh.zip")" = "$GH_SHA256" ] || { rm -rf "$tmp"; die "gh download hash mismatch"; }
    (cd "$tmp" && unzip -q gh.zip)
    mkdir -p "$RUNTIME_DIR"
    rm -rf "$RUNTIME_DIR/gh"
    mv "$tmp/gh_${GH_VERSION}_macOS_arm64" "$RUNTIME_DIR/gh"
    rm -rf "$tmp"
    GH_BIN="$RUNTIME_DIR/gh/bin/gh"
  else
    die "Install the GitHub CLI (gh) and rerun"
  fi
  if ! "$GH_BIN" auth status -h github.com >/dev/null 2>&1; then
    say "Sign in to GitHub: enter the one-time code at https://github.com/login/device and approve"
    if have_tty; then "$GH_BIN" auth login -h github.com --web --git-protocol https </dev/tty
    else "$GH_BIN" auth login -h github.com --web --git-protocol https </dev/null
    fi
  fi
  if ! "$GH_BIN" repo view "$REPO_SLUG" --json name >/dev/null 2>&1; then
    local id
    id=$("$GH_BIN" api user/repository_invitations --jq ".[] | select(.repository.full_name == \"$REPO_SLUG\") | .id" 2>/dev/null | head -n 1) || id=""
    [ -z "$id" ] || "$GH_BIN" api -X PATCH "user/repository_invitations/$id" >/dev/null || true
  fi
  "$GH_BIN" repo view "$REPO_SLUG" --json name >/dev/null 2>&1 ||
    die "This GitHub account cannot read $REPO_SLUG. Ask the owner for an invitation and rerun"
  say "gh: signed in, repository access confirmed"
}

# manifest.json(본체 pack.sh가 만든 꼴: 자산 하나가 한 줄)에서 이 트리플의 이름·해시를 꺼낸다.
asset_field() {
  # 없으면 빈 값(grep 실패로 pipefail에 걸려 말없이 끝나지 않게)
  { grep -F "\"target\": \"$TARGET\"" "$TMP/manifest.json" || true; } | head -n 1 | sed -n "s/.*\"$1\": \"\([^\"]*\)\".*/\1/p"
}

fetch_bootstrap() {
  say "Downloading the $TARGET release from $TAG"
  "$GH_BIN" release download "$TAG" -R "$REPO_SLUG" -p manifest.json -D "$TMP" ||
    die "Could not download manifest.json from $TAG"
  local name sha
  name=$(asset_field name)
  sha=$(asset_field sha256)
  if [ -z "$name" ] || ! printf '%s' "$sha" | grep -Eq '^[0-9a-f]{64}$'; then die "$TAG has no release for $TARGET"; fi
  case "$name" in */*|..*) die "Unexpected asset name $name" ;; esac
  "$GH_BIN" release download "$TAG" -R "$REPO_SLUG" -p "$name" -D "$TMP" || die "Could not download $name"
  [ "$(sha256_of "$TMP/$name")" = "$sha" ] || die "SHA-256 mismatch for $name"
  mkdir "$TMP/x"
  tar -C "$TMP/x" -xzf "$TMP/$name"
  BOOT="$TMP/x/${name%.tar.gz}/aivengers"
  [ -x "$BOOT" ] || die "The release does not contain the aivengers executable"
}

main() {
  parse_args "$@"
  pick_target
  ensure_gh
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  fetch_bootstrap
  # shortcut: setup 인자 약속(AIV-1139)이 아직 없어 무인자로 부르고, --tag만 넘긴다. 약속이 정해지면 맞춘다.
  local args=()
  [ "$TAG_GIVEN" = 0 ] || args=(--tag "$TAG")
  say "Running aivengers setup"
  local rc=0
  if have_tty; then
    "$BOOT" setup ${args[@]+"${args[@]}"} ${SETUP_ARGS[@]+"${SETUP_ARGS[@]}"} </dev/tty || rc=$?
  else
    "$BOOT" setup ${args[@]+"${args[@]}"} ${SETUP_ARGS[@]+"${SETUP_ARGS[@]}"} </dev/null || rc=$?
  fi
  [ "$rc" = 0 ] || die "aivengers setup failed (exit $rc)"
}

main "$@"
