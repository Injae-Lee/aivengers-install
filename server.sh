#!/usr/bin/env bash
# Aivengers 서버 한 줄 설치 입구(공개). 스크립트만 두고 바이너리는 두지 않는다.
#
#   curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | bash -s -- --tag v1.0.0
#
# 하는 일: 플랫폼 확인 → gh 준비(있으면 그대로, Mac에 없으면 공식 릴리스를 해시 확인해 ~/.aivengers/runtime/gh에)
# → gh 로그인·저장소 접근 확인(초대가 와 있으면 수락) → 받을 릴리스 정하기(--tag가 없으면 최신 판 릴리스 vX.Y.Z)
# → 비공개 릴리스 manifest.json에서 이 컴퓨터 묶음을 받아 sha256 확인
# → 묶음 안 `aivengers`로 `aivengers setup`(판 받기·rg·Claude CLI·서비스 등록·헬스는 setup이 함).
# → (Apple Silicon Mac) 같은 릴리스의 셸 앱(aivengers-shell-*.tar.gz)을 해시 확인해 ~/Applications/Aivengers.app에 깔고 연다.
#   gh로 받은 파일은 격리 표시가 붙지 않아 Gatekeeper 창이 뜨지 않는다(서명 없음).
# 받기 토큰은 파일로 남기지 않는다: 서버 업데이터가 받을 때마다 `gh auth token`을 읽는다.
# 옵션: --tag vX.Y.Z(기본 최신 릴리스), --no-shell(셸 앱을 깔지 않음, 셸의 첫 실행 화면이 씀),
#   --shell-only(서버 setup 없이 셸 앱만). 나머지 인자는 setup에 그대로 넘긴다(약속: 본체 AIV-1139 코멘트).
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

TAG=
TAG_GIVEN=0
SHELL_MODE=with
SETUP_ARGS=()
GH_BIN=""
TARGET=""
TMP=""

say() { printf '==> %s\n' "$*"; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }
sha256_of() { if has shasum; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

# 판마다 릴리스 하나(태그 vX.Y.Z). 서버 업데이터도 같은 최신 릴리스를 읽는다.
is_release() { printf '%s' "$1" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'; }

have_tty() {
  [ "${AIVENGERS_NO_TTY:-}" != 1 ] || return 1
  [ -r /dev/tty ] && [ -w /dev/tty ] && { : </dev/tty; } 2>/dev/null
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --tag) [ $# -ge 2 ] || die "--tag needs a value"; TAG="$2"; TAG_GIVEN=1; shift 2 ;;
      --tag=*) TAG="${1#*=}"; TAG_GIVEN=1; shift ;;
      --no-shell) SHELL_MODE=no; shift ;;
      --shell-only) SHELL_MODE=only; shift ;;
      -h|--help) sed -n '2,17p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null | sed 's/^# \{0,1\}//' || true; exit 0 ;;
      *) SETUP_ARGS+=("$1"); shift ;;
    esac
  done
  [ "$TAG_GIVEN" = 0 ] || is_release "$TAG" || die "Use vX.Y.Z as the tag"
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

# --tag가 없으면 GitHub 최신 릴리스(초안·사전 릴리스는 빠짐)를 받는다. setup에는 태그를 넘기지 않아 서버도 최신을 따라간다.
resolve_tag() {
  [ -z "$TAG" ] || return 0
  TAG=$("$GH_BIN" api "repos/$REPO_SLUG/releases/latest" --jq .tag_name 2>/dev/null) || die "Could not find the latest release of $REPO_SLUG"
  is_release "$TAG" || die "The latest release ($TAG) is not a vX.Y.Z release"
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

# 셸 앱(Tauri). 릴리스에 아직 셸 자산이 없으면 알리고 넘어간다(서버 설치는 그대로 끝남).
install_shell() {
  [ "$SHELL_MODE" != no ] || return 0
  if [ "$TARGET" != aarch64-apple-darwin ]; then
    [ "$SHELL_MODE" != only ] || die "The Aivengers app is only built for Apple Silicon Macs"
    return 0
  fi
  local asset="aivengers-shell-$TARGET.tar.gz" dir="$TMP/shell"
  mkdir -p "$dir"
  say "Downloading the Aivengers app from $TAG"
  if ! "$GH_BIN" release download "$TAG" -R "$REPO_SLUG" -p "$asset" -p "$asset.sha256" -D "$dir"; then
    [ "$SHELL_MODE" != only ] || die "$TAG has no Aivengers app yet"
    printf 'Warning: %s has no Aivengers app yet; the server is installed, open http://127.0.0.1:45180\n' "$TAG" >&2
    return 0
  fi
  [ "$(sha256_of "$dir/$asset")" = "$(cut -d' ' -f1 "$dir/$asset.sha256")" ] || die "SHA-256 mismatch for $asset"
  mkdir "$dir/x"
  tar -C "$dir/x" -xzf "$dir/$asset"
  [ -x "$dir/x/Aivengers.app/Contents/MacOS/aivengers-shell" ] || die "$asset does not contain Aivengers.app"
  local dest="$HOME/Applications/Aivengers.app"
  mkdir -p "$HOME/Applications"
  # 도는 셸이 있으면 끝낸 뒤 바꾼다(없으면 아무 일도 안 함).
  osascript -e 'quit app id "app.aivengers.shell"' >/dev/null 2>&1 || true
  rm -rf "$dest.old"
  [ ! -e "$dest" ] || mv "$dest" "$dest.old"
  mv "$dir/x/Aivengers.app" "$dest"
  rm -rf "$dest.old"
  # 앱 링크(aivengers://)를 바로 쓰게 LaunchServices에 알린다. 실패해도 앱을 처음 열 때 등록된다.
  local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  [ ! -x "$lsregister" ] || "$lsregister" -f "$dest" >/dev/null 2>&1 || true
  say "Installed $dest"
  open "$dest" || true
}

main() {
  parse_args "$@"
  pick_target
  ensure_gh
  resolve_tag
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  if [ "$SHELL_MODE" = only ]; then install_shell; return 0; fi
  fetch_bootstrap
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
  install_shell
}

main "$@"
