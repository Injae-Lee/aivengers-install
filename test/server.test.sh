#!/bin/sh
# shellcheck disable=SC2016,SC2034  # check는 eval로 늦게 펼친다(RC도 거기서 읽음).
# server.sh(서버 한 줄 입구) 흐름 시험. 플랫폼 확인을 건너뛰고(AIVENGERS_INSTALL_SKIP_PLATFORM=1) 가짜 gh가 로컬 폴더를 릴리스처럼 내준다.
# 사용법: sh test/server.test.sh   (BOOT_BASH=/bin/bash로 macOS 기본 bash 3.2에서 돌린다)
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
ENTRY=$HERE/../server.sh
FAILS=0
PASSES=0
ok() { PASSES=$((PASSES + 1)); echo "PASS $*"; }
ng() { FAILS=$((FAILS + 1)); echo "FAIL $*"; }
check() { if eval "$1"; then ok "$2"; else ng "$2 ($1)"; fi; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home" "$T/bin" "$T/rel" "$T/stage/aivengers-1.0.0-aarch64-apple-darwin"
# 묶음 안 aivengers: 받은 인자를 남긴다
cat >"$T/stage/aivengers-1.0.0-aarch64-apple-darwin/aivengers" <<EOF
#!/bin/sh
printf '%s\n' "\$@" >"$T/setup-args"
EOF
chmod +x "$T/stage/aivengers-1.0.0-aarch64-apple-darwin/aivengers"
tar -C "$T/stage" -czf "$T/rel/aivengers-1.0.0-aarch64-apple-darwin.tar.gz" aivengers-1.0.0-aarch64-apple-darwin
good=$(sha "$T/rel/aivengers-1.0.0-aarch64-apple-darwin.tar.gz")
manifest() {
  cat >"$T/rel/manifest.json" <<EOF
{
  "version": "1.0.0",
  "assets": [
    {"target": "x86_64-unknown-linux-gnu", "name": "aivengers-1.0.0-x86_64-unknown-linux-gnu.tar.gz", "sha256": "$(printf '%064d' 0)", "size": 1},
    {"target": "aarch64-apple-darwin", "name": "aivengers-1.0.0-aarch64-apple-darwin.tar.gz", "sha256": "$1", "size": 1}
  ]
}
EOF
}
# 가짜 gh: 로그인·저장소 접근은 됨, release download는 $T/rel에서 복사하고 받은 태그를 남긴다
cat >"$T/bin/gh" <<EOF
#!/bin/sh
case "\$1 \$2" in
  "auth status"|"repo view") exit 0 ;;
  "release download")
    printf '%s\n' "\$3" >"$T/tag"
    shift 3; dir=""; names=""
    while [ \$# -gt 0 ]; do
      case "\$1" in -p) names="\$names \$2"; shift 2 ;; -D) dir=\$2; shift 2 ;; *) shift ;; esac
    done
    for n in \$names; do cp "$T/rel/\$n" "\$dir/" || exit 1; done ;;
  *) exit 2 ;;
esac
EOF
chmod +x "$T/bin/gh"

run() {
  rm -f "$T/setup-args"
  set +e
  env HOME="$T/home" PATH="$T/bin:$PATH" AIVENGERS_INSTALL_SKIP_PLATFORM=1 AIVENGERS_NO_TTY=1 \
    "${BOOT_BASH:-bash}" "$ENTRY" "$@" >"$T/out" 2>&1
  RC=$?
  set -e
}

manifest "$good"
run
check '[ "$RC" -eq 0 ]' "첫 실행 성공"
check '[ "$(cat "$T/tag")" = aivengers-main ]' "기본은 main 채널 릴리스"
check '[ "$(tr "\n" " " <"$T/setup-args")" = "setup " ]' "묶음 안 aivengers로 setup을 무인자로 부름"

run --tag aivengers-v1.2.3 --foo
check '[ "$RC" -eq 0 ] && [ "$(cat "$T/tag")" = aivengers-v1.2.3 ]' "--tag의 릴리스를 받음"
check '[ "$(tr "\n" " " <"$T/setup-args")" = "setup --tag aivengers-v1.2.3 --foo " ]' "--tag와 나머지 인자를 setup에 넘김"

run --tag v1
check '[ "$RC" -ne 0 ] && grep -q "aivengers-vX.Y.Z" "$T/out"' "이상한 태그는 거절"

manifest "$(printf '%064d' 1)"
run
check '[ "$RC" -ne 0 ] && [ ! -f "$T/setup-args" ] && grep -q "SHA-256 mismatch" "$T/out"' "해시가 다르면 setup을 부르지 않음"

manifest "$good"
AIV_TARGET=aarch64-unknown-linux-gnu run
check '[ "$RC" -ne 0 ] && [ ! -f "$T/setup-args" ] && grep -q "no release for" "$T/out"' "이 컴퓨터 묶음이 없으면 멈춤"

echo "passed $PASSES, failed $FAILS"
[ "$FAILS" -eq 0 ] || { cat "$T/out"; exit 1; }
