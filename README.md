# aivengers-install

Aivengers 설치 한 줄 입구. 초대받은 사람만 쓸 수 있습니다(본체 저장소는 비공개).

## 요약

- 터미널에서 한 줄(`server.sh`)을 실행하면 gh 로그인과 저장소 접근을 확인하고, 비공개 릴리스에서 이 컴퓨터 판을 받아 설치합니다.
- 받는 판: 최신 판 릴리스 `vX.Y.Z`(`--tag vX.Y.Z`로 고정 가능). 설치한 서버는 그 뒤에도 최신 릴리스를 따라 업데이트합니다.
- 지원: Apple Silicon Mac. Windows는 본체 저장소의 Windows 네이티브 시험판 설치 파일(`windows-native` 릴리스)을 씁니다.
- 에이전트(Claude Code)에 한 줄만 주고 설치: 아래 'Mac(에이전트용)'
- 설치 뒤 사람 손이 남는 것은 직군 템플릿 고르기뿐입니다: 아래 '설치 뒤'

## Mac

터미널에서:

```sh
curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | bash
```

- 하는 일: gh 준비(없으면 공식 릴리스를 해시 확인해 `~/.aivengers/runtime/gh`) → GitHub 로그인·저장소 접근 확인(초대가 와 있으면 수락) → 최신 릴리스에서 이 컴퓨터 판을 받아 sha256 확인 → `aivengers setup`(판 받기·Claude CLI·서비스 등록·헬스) → 같은 릴리스의 앱을 `~/Applications/Aivengers.app`에 깔고 엶
- 브라우저: `http://127.0.0.1:45180`
- 사람 손(화면 승인뿐):

| 단계 | 언제 | 할 일 |
|---|---|---|
| GitHub | 처음 한 번 | 찍힌 8자리 코드를 https://github.com/login/device 에 넣고 승인(저장소 초대 필요, 초대 수락은 설치기가 함) |
| Claude | 설치 중 안내가 나오면 | 안내대로 Claude 로그인을 승인 |

- 옵션: `--tag vX.Y.Z`(기본 최신 릴리스), `--no-shell`(앱을 깔지 않음), `--shell-only`(서버 setup 없이 앱만 깔거나 새로 받기). 나머지 인자는 `aivengers setup`에 그대로 넘깁니다. 터미널 없이(에이전트가) 돌릴 때는 `AIVENGERS_NO_TTY=1`
- 앱만 다시 받기: `curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | bash -s -- --shell-only`
- 판 받기 토큰은 파일로 남기지 않습니다. 서버가 새 판을 받을 때마다 `gh auth token`을 읽습니다. gh에서 로그아웃하면 웹 설정 '업데이트'에 '받을 권한이 없습니다'가 뜹니다
- 자세한 내용: 본체 저장소 `docs/install-server-rust.md`

### Mac(에이전트용)

사람이 Mac Claude Code에 붙여 넣는 한 줄:

```
https://github.com/Injae-Lee/aivengers-install 의 README 'Mac(에이전트용)' 절을 읽고 그대로 따라 Aivengers를 이 Mac에 설치해 줘.
```

에이전트가 할 일:

1. `uname -sm`이 `Darwin arm64`인지 봅니다. 아니면 "Apple Silicon Mac만 지원합니다"라고 말하고 멈춥니다
2. `curl -fsSL https://raw.githubusercontent.com/Injae-Lee/aivengers-install/main/server.sh | AIVENGERS_NO_TTY=1 bash`를 **백그라운드로** 실행하고 출력을 계속 읽습니다
   - `one-time code: XXXX-XXXX`가 보이면 그 코드와 https://github.com/login/device 를 사람에게 보여 주고 승인을 기다립니다(설치기가 스스로 이어 감)
   - `cannot read Injae-Lee/Aivengers`가 보이면 "저장소 주인에게 이 GitHub 계정의 초대를 부탁해 주세요. 초대가 오면 알려 주세요"라고 말합니다. 사람이 알려 주면 2번 명령을 그대로 다시 돌립니다(초대 수락은 설치기가 함)
   - Claude 로그인 안내가 보이면 그 안내를 사람에게 그대로 전하고 기다립니다. 로그인 명령을 대신 치지 않습니다
3. 명령이 0으로 끝나면 아래를 돌려 `# · PASS/FAIL · 출력 한 줄` 표로 보고합니다
   - `curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:45180/api/auth/me` → `200`
   - `ls -d ~/Applications/Aivengers.app` → 있음
4. 4번 표를 보고한 뒤 아래 '설치 뒤' 절을 사람에게 그대로 전합니다. 봇·팀·설정을 대신 바꾸지 않습니다

- 멈출 조건: 0 아닌 종료 코드이거나 `Error:`가 찍히면 고치려 하지 말고 마지막 30줄과 함께 멈춥니다(같은 명령을 다시 돌리면 이어 감)
- 금지: 비밀번호를 묻거나 대신 넣기(`sudo`를 직접 돌리지 않음), 토큰·키 파일 내용 출력(`~/.config/gh/hosts.yml`, `.credentials.json`)

## 설치 뒤

- 따로 세팅할 것이 없습니다. 설치가 끝나면 아래가 이미 갖춰져 있습니다
  - 매니저 봇 `manager`: 웹 홈(`http://127.0.0.1:45180`)이나 앱에서 바로 말을 걸면 됩니다
  - 기본 메모리·스킬: 일하는 방식의 출발점. 화면에 '기본' 배지로 보이고, 고치거나 지워도 됩니다(고친 것은 업데이트가 덮어쓰지 않음)
  - 학습·정리 기능: 봇이 쓰면서 배운 것을 메모리·스킬로 남기고 정리하는 기능이 기본으로 켜져 있습니다
- 사람 손이 남는 것

| 할 일 | 어떻게 | 안 하면 |
|---|---|---|
| 직군 템플릿 고르기 | 매니저에게 "aivengers-setup 스킬대로 세팅해 줘"라고 말합니다. 하는 일을 한 문장으로 답하면 매니저가 맞는 템플릿의 미리보기를 보여 주고, 승인하면 작업자 봇·팀을 만듭니다 | 매니저 혼자 일합니다. 나중에 해도 됩니다 |

## 개발

- 시험: `sh test/server.test.sh`(리눅스에서도 돎)
- PR마다 shellcheck와 시험이 돕니다(`.github/workflows/check.yml`)
- `install-server-rust.sh`는 본체 저장소 `scripts/install-server-rust.sh`의 사본입니다. 여기서 손으로 고치지 않습니다: 본체 main이 바뀌면 `mirror` 워크플로(`.github/workflows/mirror.yml`, 15분마다)가 맞추고 `mirror.sha256`을 갱신합니다. 기준 본체 커밋은 `sync:` 커밋 제목에 있습니다. 급하면 `gh workflow run mirror`
