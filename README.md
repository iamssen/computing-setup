# computing-setup

맥북과 맥미니 서버의 세팅 문서, 그리고 그 세팅을 점검·설치하는 fish 명령 모음.

## 설치

fish 셸에서 처음 한 번만 실행한다.

```fish
source functions.fish
```

명령들이 바로 등록되고, fish의 `conf.d`에 링크가 만들어져 이후의 셸에서는 자동으로 등록된다.
`jq`가 필요하다(`brew install jq`).

## 명령

| 명령 | 하는 일 |
| --- | --- |
| `computing-setup` | 설치·업데이트 상태와 인증서 만료일을 점검하고 실행할 명령을 안내한다. 아무것도 변경하지 않는다 |
| `check-node-update` | Node.js 업데이트를 확인한다 |
| `install-node <release-directory>` | Node.js 공식 pkg를 설치한다 (예: `latest`, `latest-v26.x`, `v26.3.0`) |
| `check-dagu-update` | Dagu 업데이트를 확인한다 |
| `setup-dagu <host> <port>` | Dagu를 처음 설치하고 서비스로 등록한다 |
| `update-dagu` | Dagu를 업데이트하고 서비스를 다시 시작한다 |
| `install-dagu-dags` | [dags](dags/)의 DAG를 Dagu에 설치한다 |
| `pm2 ...` | pm2 wrapper. DAG를 설치한 기기에서는 pm2 daemon을 Dagu로만 띄운다 (아래 참고) |
| `pushover [options] <channel> "message"` | 아이폰으로 알림을 보낸다. 옵션은 channel 앞에 둔다: `--priority`, `--title`, `--url`, `--url-title`, emergency(`--priority 2`)의 `--retry`·`--expire`·`--tags` |
| `pushover --cancel-tag <tag> <channel>` | 그 tag가 붙은 emergency 알림의 반복을 멈춘다 |
| `validate-signing-identity <identity>` | 코드 서명 인증서가 유효한지 확인한다 |
| `apply-app-icons` | [app-icons/apps.json](app-icons/apps.json)의 앱에 아이콘을 적용한다 (아래 참고) |

## 환경 변수

| 변수 | 쓰는 명령 |
| --- | --- |
| `SIGNING_IDENTITY` | `setup-dagu`, `update-dagu`, `computing-setup`. 서명 인증서의 SHA-1 지문 |
| `PUSHOVER_USER` | `pushover` |
| `PUSHOVER_CHANNEL_<대문자 채널>` | `pushover <채널>`. 채널별 앱 토큰 |

SSH 세션에서 로그인 키체인이 잠겨 있으면 `setup-dagu`, `update-dagu`의 서명이 `errSecInternalComponent`로 실패한다.
그래서 SSH 세션에서 키체인이 잠겨 있으면 `computing-setup`과 `check-dagu-update`가 먼저
`security unlock-keychain ~/Library/Keychains/login.keychain-db`를 실행하라고 안내한다.

`computing-setup`의 Certificates 섹션은 `SIGNING_IDENTITY`의 코드 서명 인증서와 `~/Certifications/*.pem`(mkcert 인증서,
`rootCA.pem`)이 만료되기까지 남은 날을 보여준다. 30일 이하로 남았거나 만료되었으면 갱신 방법을 적은 문서를 여는 명령을 안내한다.

## Dagu DAG

맥미니 서버에서만 설치한다. `install-dagu-dags`가 `dags/<이름>.yaml`을 `~/.config/dagu/dags/computing-setup-<이름>.yaml`로
복사하고 `working_dir`(이 저장소)와 `group: computing-setup`을 덧붙인다. 내용이 바뀐 DAG만 다시 쓰고,
`dags/`에서 사라진 `computing-setup-*.yaml`은 지운다.

| DAG | 하는 일 |
| --- | --- |
| `computing-setup-deploy` | 10분마다 원격 브랜치의 새 커밋을 fast-forward로 받고 DAG를 다시 설치한다 |
| `computing-setup-pm2-update` | 예약 없음. `pm2 update`로 pm2 daemon을 다시 띄운다. Dagu 웹 화면에서 직접 실행할 수도 있다 |

## pm2 daemon은 Dagu로만 띄운다

macOS는 Dropbox 같은 보호 폴더의 접근 권한을 프로세스를 띄운 앱 기준으로 판정한다.
SSH나 Terminal에서 pm2 daemon을 띄우면 daemon과 그 앱들이 그 앱(SSH, Terminal)의 권한을 물려받는다.
SSH에는 Dropbox 권한이 없어 앱이 `EPERM`으로 실패하고, Terminal에서 띄우면 Terminal에도 따로 권한을 줘야 한다.
그래서 daemon은 이미 권한을 가진 Dagu에서만 띄운다.

`computing-setup-pm2-update` DAG가 설치된 기기에서는 fish의 `pm2` wrapper가 다음처럼 동작한다.
DAG가 없는 기기(맥북)와 Dagu step 안에서는 pm2를 그대로 실행한다.

| 명령 | 동작 |
| --- | --- |
| `pm2 update`, `pm2 resurrect` | `dagu enqueue computing-setup-pm2-update`로 넘긴다. Dagu 서비스가 꺼내 실행한다 |
| `pm2 kill` | 막는다. 다음 pm2 명령이 이 셸에서 daemon을 새로 띄우기 때문이다 |
| 그 밖의 명령 | daemon이 떠 있으면 그대로 실행하고, 없으면 막는다. 없을 때 실행하면 이 셸에서 daemon이 뜬다 |

`dagu start`가 아니라 `dagu enqueue`를 쓴다. `dagu start`는 명령을 실행한 셸 안에서 DAG를 돌려 그 셸의 권한을 물려받는다.
막힌 명령을 꼭 실행해야 하면 `command pm2 ...`로 wrapper를 건너뛴다.
`install-node`가 Node.js 버전을 바꾼 뒤 실행하는 `pm2 update`도 이 wrapper를 거친다.

## 앱 아이콘

Chrome Apps 같은 앱의 아이콘을 macOS Dock의 다른 앱과 같은 모양과 크기로 바꾼다. 맥북에서 쓴다.

1. Claude Design 캔버스 [App icons](https://claude.ai/artifact/DcuQUTgugaG86NyvjJRJor)에서 아이콘을 추가하거나 고친다.
   새 아이콘은 base artboard를 복제해 시작한다. 바꾼 아이콘은 Claude에게 `app-icons/<이름>.svg`로 옮기게 한다.
2. [app-icons/apps.json](app-icons/apps.json)에 앱 경로와 아이콘 이름을 적는다. 경로는 절대 경로나 `~/`로 시작한다.

   ```json
   {
     "~/Applications/Chrome Apps.localized/Duolingo.app": "duolingo.com"
   }
   ```

3. `apply-app-icons`를 실행한다.

`apply-app-icons`는 앱마다 `app-icons/<이름>.svg`를 1024×1024 PNG(`app-icons/<이름>.png`, git 제외)로 렌더링해
지금 아이콘과 비교한다. 같으면 건너뛰고(`up to date`), 다르면 앱에 정상 종료를 요청해 최대 10초 기다린 뒤 아이콘을
적용하고(`applied`) 실행 중이던 앱을 다시 연다. 종료가 거부되거나 시간이 지나면 그 앱은 건너뛴다. 하나라도 실패하면
종료 코드가 1이다. AppKit 작업은 `swift`로 실행하는 [icon.swift](functions/app-icons/icon.swift)가 맡으므로 Xcode나
Command Line Tools가 필요하다.

SVG는 1024×1024 캔버스에 몸체(824×824)를 (100, 100)에 둔다. macOS는 이미지 전체를 아이콘 칸으로 쓰므로,
여백 없이 잘라 낸 이미지는 Dock에서 다른 앱보다 크게 보인다. 다른 크기의 SVG는 렌더링하지 않는다.

## CodexBar hook

[codexbar-hook.fish](codexbar-hook.fish)는 CodexBar의 이벤트(`quota_low`, `quota_reached`, `quota_reset` 등)를
`pushover system "<메시지>"`로 보낸다. CodexBar의 Settings > Hooks에서 규칙을 만들고 executable에 이 파일의
절대 경로를 넣는다. arguments는 비워 두고, 제한 시간은 30초로 둔다.
fish는 `/opt/homebrew/bin/fish`에 있어야 한다.

리셋 알림은 그 window(session, weekly)에서 `quota_low`나 `quota_reached`가 먼저 왔을 때만 보낸다.
`quota_low`는 알림 없이 `~/.local/state/computing-setup/codexbar/`에 표시만 남기므로, `quota_low` 규칙도 함께 만든다.
리셋은 `quota_reset`과 `usage_updated` 두 이벤트로 알아채므로 두 규칙을 모두 만든다. CodexBar가 리셋을 놓치면
`quota_reset`이 오지 않기 때문이다. `usage_updated`는 알림을 보내지 않고 리셋 판정에만 쓴다.
리셋 시각이 있으면 표시할 때보다 30분 넘게 뒤로 갔을 때, 없으면 사용량이 10%p 이상 떨어졌을 때 리셋으로 본다.
`quota_low`의 threshold는 사용한 비율(0~1)이다. 비워 두면 CodexBar 알림 설정의 남은 사용량 기준(기본 50%, 20%)을 쓴다.

세팅 순서와 배경은 [기기 세팅.md](기기%20세팅.md)와 [setup](setup/)에 있다.
