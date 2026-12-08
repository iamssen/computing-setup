# SSH 원격에서 로컬 Cursor 열기

iTerm2로 SSH 접속한 원격 셸에서 `cursor <경로>`를 실행하면, 로컬 Mac의 Cursor가 아래 명령과 같은 방식으로 원격 폴더를 연다.

```
cursor --remote ssh-remote+<user>@<server-ip> <원격 절대경로>
```

> 상태: 설정 완료 후 실제 동작 여부는 아직 확인하지 않았다. 아래 "테스트" 항목으로 검증할 것.

## 구조

1. 원격의 fish 함수 `cursor`가 인자를 절대경로로 바꾸고 base64로 인코딩한 뒤, iTerm2 custom control sequence(`OSC 1337 ; Custom=id=<secret>:<payload>`)를 화면에 출력한다.
2. 로컬 iTerm2의 AutoLaunch Python 스크립트(`CustomControlSequenceMonitor`)가 secret이 일치하는 sequence를 받는다.
3. 로컬 스크립트가 `cursor --remote ssh-remote+<host> <경로...>`를 실행한다.

SSH 포트 포워딩이나 로컬 daemon이 필요 없고, 중첩 SSH나 tmux 안에서도 동작하는 방식이다.

## 로컬 설정 (iTerm2)

### 1. Python API 켜기

- iTerm2 → 설정 → 일반 → 매직 → `Python API 켜기` 체크
- 아래의 `"자동화" 권한 필요` 옵션은 iTerm2 외부 프로그램용이므로 그대로 둔다. iTerm2가 직접 실행하는 AutoLaunch 스크립트에는 해당하지 않는 것으로 보인다.

### 2. Python 런타임 설치

AutoLaunch 스크립트는 iTerm2 전용 Python 런타임이 없으면 실행되지 않는다. 오류 메시지도 남지 않는다.

- 스크립트 → 관리 → `Python REPL 열기`를 실행하면 런타임이 설치된다. REPL이 뜨면 설치된 것이다.
- `이미 다운로드한 Python 런타임 설치` 메뉴는 런타임 파일을 미리 받아 둔 경우에만 활성화된다.

### 3. AutoLaunch 스크립트

위치: `~/Library/Application Support/iTerm2/Scripts/AutoLaunch/cursor_remote.py`

```python
#!/usr/bin/env python3
import asyncio
import base64
import binascii
import iterm2

SECRET = "<공유 secret>"                   # 원격 fish 함수와 동일하게
REMOTE = "ssh-remote+<user>@<server-ip>"
CURSOR = "/usr/local/bin/cursor"          # 로컬에서 `which cursor` 결과

async def main(connection):
    async with iterm2.CustomControlSequenceMonitor(
            connection, SECRET, r"^cursor:([A-Za-z0-9+/=,]+)$") as mon:
        while True:
            match = await mon.async_get()
            try:
                paths = [base64.b64decode(p).decode()
                         for p in match.group(1).split(",") if p]
            except (binascii.Error, UnicodeDecodeError):
                continue
            # 절대경로만 허용 (옵션/임의 인자 차단)
            paths = [p for p in paths if p.startswith("/")]
            if not paths:
                continue
            proc = await asyncio.create_subprocess_exec(
                CURSOR, "--remote", REMOTE, *paths)
            asyncio.create_task(proc.wait())

iterm2.run_forever(main)
```

- secret은 `openssl rand -hex 16` 등으로 생성한다.
- AutoLaunch 스크립트는 iTerm2가 시작될 때 실행된다. 파일을 추가하거나 수정했다면 iTerm2를 ⌘Q로 종료한 뒤 다시 실행한다.
- 실행 여부는 스크립트 → 관리 → 콘솔(⌥⌘J)에서 확인한다. "실행 중" 탭에 `cursor_remote`가 있어야 한다.

## 원격 설정 (fish)

위치: 원격의 `~/.config/fish/functions/cursor.fish`

```fish
function cursor --description 'Open in local Cursor via iTerm2'
    set -l secret '<공유 secret>'
    test (count $argv) -eq 0; and set argv .
    set -l targets
    for a in $argv
        string match -q -- '-*' $a; and continue   # 옵션은 무시
        set -a targets (printf '%s' (path resolve $a) | base64 | string join '')
    end
    test (count $targets) -eq 0; and return 1
    set -l payload "cursor:"(string join , $targets)
    if set -q TMUX
        printf '\ePtmux;\e\e]1337;Custom=id=%s:%s\a\e\\' $secret $payload
    else
        printf '\e]1337;Custom=id=%s:%s\a' $secret $payload
    end
end
```

- `path resolve`는 fish 3.5 이상에서 쓸 수 있는 것으로 알고 있다(미확인). 원격에서 `fish --version`으로 확인한다.
- 원격에서 tmux를 쓰면 `~/.tmux.conf`에 `set -g allow-passthrough on`을 추가한다.

## 테스트

1. 로컬 iTerm2에서 SSH 없이 실행해 본다. 로컬 스크립트만 검증하는 단계다.
   ```fish
   printf '\e]1337;Custom=id=%s:cursor:%s\a' '<공유 secret>' (printf '%s' /Users/<user>/.config/fish | base64)
   ```
   Cursor가 원격의 `/Users/<user>/.config/fish`를 열면 로컬 쪽은 정상이다.
2. SSH로 접속한 뒤 원격에서 실행한다.
   ```fish
   cd ~/.config/fish
   cursor .
   ```

## 문제 해결 기록

| 증상 | 원인 | 조치 |
|---|---|---|
| 스크립트 콘솔에 `iTerm2 App`만 보이고 `cursor_remote`가 없음 | Python 런타임 미설치 | 관리 → `Python REPL 열기`로 런타임 설치 |
| 스크립트 메뉴에 `관리` 외 항목이 없음 | 스크립트 파일이 iTerm2 Scripts 폴더 밖에 있음 | 아래 fish `~` 문제 확인 후 파일 이동, iTerm2 재시작 |
| `cd "~/Library/..."` 후 창 제목이 `~/~/L/A/...` | fish는 따옴표 안의 `~`를 확장하지 않음. 그래서 홈 아래에 `~`라는 이름의 폴더가 생김 | 따옴표 없이 `~/Library/Application\ Support/...`로 쓰거나 `"$HOME/..."`로 쓴다 |

- 잘못 생긴 `$HOME/~` 폴더는 Finder에서 휴지통으로 옮긴다. 터미널에서 지울 때는 반드시 `rm -r "$HOME/~"` 형태로 쓴다. `rm -r ~`로 잘못 입력하면 홈 폴더 전체가 지워진다.

## 제약 및 보안

- 접속 대상 호스트(`<user>@<server-ip>`)가 로컬 스크립트에 고정되어 있다. 원격 호스트가 여러 대라면 원격이 호스트명을 함께 보내고, 로컬에서는 허용 목록과 대조하도록 바꿔야 한다.
- `-n`, `-g file:line` 같은 Cursor 옵션은 전달하지 않는다. 원격 출력만으로 로컬 명령의 옵션이 바뀌지 않도록 막아 둔 것이다.
- 원격에서 출력되는 텍스트(예: `cat`으로 연 파일)도 이 sequence를 보낼 수 있다. secret과 "절대경로만 허용" 필터는 이 경우를 막기 위한 장치다.
- 이미 Cursor가 실행 중일 때 `--folder-uri vscode-remote://...` 방식으로 열면 아무 일도 일어나지 않는다는 제3자 버그 보고가 있다(Cursor 포럼). 여기서는 `--remote` 방식을 쓴다.

## 참고

- iTerm2 Python API — Daemons(AutoLaunch): https://iterm2.com/python-api/tutorial/daemons.html
- iTerm2 Custom Escape Sequence 예제: https://iterm2.com/python-api/examples/create_window.html
- iTerm2 Python API 보안: https://iterm2.com/python-api-auth.html
