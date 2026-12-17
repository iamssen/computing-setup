# 코드 작성 규약

`functions/`의 코드를 추가하거나 고칠 때 따른다.
사용자용 설명은 [README.md](README.md)에 있고, 명령을 추가하거나 바꾸면 그 표를 함께 고친다.
문서는 이 두 파일로 충분하다. 새 문서 파일을 만들지 않는다.

## 구조

```
functions.fish                 로더. functions/*/main.fish를 모두 읽고, 대화형 셸이면 conf.d에 자신을 연결한다
functions/
  _shared/
    main.fish                  여러 모듈이 쓰는 비공개 fish 헬퍼
    lib.sh                     모든 main.sh가 source하는 bash 공용 함수
  <모듈>/
    main.fish                  fish 명령 정의 (필수)
    main.sh                    구현 스크립트 (선택)
    *.swift                    main.sh가 실행하는 AppKit helper (선택, app-icons/icon.swift)
    tests/test_*.py            테스트
```

- 이 저장소가 설치를 관리하는 도구만 자기 모듈(`functions/<도구>/`)과 `check-<도구>-update` 명령을 갖는다.
- brew, rustup, npm처럼 상태만 보여주는 외부 도구는 `computing-setup/main.fish` 안의 비공개 함수 `_computing_setup_check_<도구>`로 둔다.
  인증서 만료 점검(`_computing_setup_check_certificates`)도 여기에 둔다.
- `computing-setup`에 섹션을 추가하려면 `computing-setup` 함수의 `titles`와 `checks` 목록에 한 줄씩 더한다. 번호는 자동으로 매겨진다.

## fish와 bash의 역할

| | `main.fish` | `main.sh` |
| --- | --- | --- |
| 역할 | 사용자가 부르는 명령, 출력 꾸미기, 명령 조합 | 내려받기·검증·설치처럼 중간에 실패하면 멈추거나 되돌려야 하는 작업 |
| 인자 검증 | 하지 않는다. `$argv`를 그대로 넘긴다 | 여기서만 한다 |
| 경로 같은 상수 | 두지 않는다 | 여기에만 둔다 |

- `main.sh`는 서브커맨드로 나눈다(`main.sh check`, `main.sh install <...>`). `--check` 같은 내부용 옵션을 만들지 않는다.
- 사용자는 fish 명령만 보므로, `main.sh`의 사용법 메시지에는 fish 명령 이름을 쓴다(`Usage: install-node <release-directory>`).
- 다른 모듈의 구현이 필요하면 그 모듈의 `main.sh`를 `/bin/bash`로 실행한다. fish 함수는 bash에서 부를 수 없다.
- 작업이 짧고 되돌릴 것이 없으면 `main.sh` 없이 fish만으로 작성해도 된다(`pushover`).

### fish

- 모듈 디렉토리는 `(status dirname)`으로 얻고, 함수에는 `--inherit-variable`로 넘긴다.
- 공개 명령에는 `--description`을 붙인다.
- 비공개 함수는 `_computing_setup_` 접두사를 쓴다. 여러 모듈이 쓰면 `_shared/main.fish`에 둔다.
- 스크립트는 `/bin/bash "$script" <서브커맨드> $argv`로 실행한다.
- 출력을 `_computing_setup_format`에 파이프했다면 `return $pipestatus[1]`로 스크립트의 종료 코드를 돌려준다.

### bash

- `/bin/bash`는 macOS 기본 3.2다. `mapfile`, 연관 배열, `${var,,}`을 쓸 수 없다.
- `set -euo pipefail`로 시작하고 `_shared/lib.sh`를 source한다.
- `fail`, `usage_error`, `download`, `version_is_newer`는 `lib.sh`의 것을 쓴다. 두 스크립트가 같은 함수를 갖게 되면 `lib.sh`로 옮긴다.
- 서브커맨드는 `cmd_<이름>` 함수로 작성하고 파일 끝의 `main "$@"`에서 분기한다. 함수 밖에는 상수와 상태 변수만 둔다.
- `$(...)` 안에서는 `set -e`가 꺼진다. 그 안에서 호출되는 함수는 `|| return`으로 실패를 직접 반환한다.
- `set -e`에 기대는 함수를 `if`나 `||` 뒤에서 호출하지 않는다. 그 안에서도 `set -e`가 꺼진다.
- 시스템을 변경하는 스크립트는 변경 전에 `trap`으로 정리·복구를 예약한다.

### Swift

- AppKit처럼 bash로 할 수 없는 macOS 프레임워크 작업만 모듈 안의 Swift 파일에 둔다. 인자 검증, 경로 상수, 설정 해석은 여전히 `main.sh`가 한다.
- `main.sh`가 `swift "$helper" <서브커맨드> ...`로 실행한다. 컴파일하지 않는다. 시작에 0.3초쯤 걸린다.
- 실패하면 이유를 stderr에 쓰고 `1`, 인자가 틀리면 `2`로 끝난다. 결과는 stdout의 마지막 줄로 돌려준다.
- 경고 없이 컴파일되어야 한다(`swiftc -typecheck`). 경고는 실행할 때마다 stderr에 나온다.

## 종료 코드

| 코드 | 의미 |
| --- | --- |
| `0` | 성공. 점검에서는 최신 상태 |
| `1` | 실패 |
| `2` | 인자 오류 |
| `100` | 점검 결과 업데이트나 갱신할 인증서가 있다 (`EXIT_UPDATE_AVAILABLE`) |
| `101` | 점검 결과 설치되어 있지 않다 (`EXIT_NOT_INSTALLED`) |

`100`과 `101`은 점검 명령(`check-*`, `_computing_setup_check_*`)만 쓴다.
`computing-setup`은 `_computing_setup_check_succeeded`로 `0`, `100`, `101`을 모두 정상으로 본다.

## 점검 출력

`_computing_setup_format`이 아래 형식들에 색을 입힌다. 문구를 바꾸면 색이 빠진다.

- `[Update v1.0.0 → v1.1.0] update-dagu`: 대괄호 안에 할 일, 그 뒤에 실행할 명령
- `Dagu - up to date: v1.1.0` 또는 `Dagu - newer than latest: v1.2.0`
- `rootCA.pem - valid: 3507 days left (2036-06-21)`: 유효한 인증서

## 주석과 메시지

- 주석은 한국어 평서문(`~한다`)으로 쓴다. 명령과 스크립트가 터미널에 출력하는 메시지(안내, 오류, 사용법)는 영어로 쓴다.
이 규칙은 코드의 출력 문구에만 해당한다.
- 파일 첫머리에 그 파일이 하는 일을 쓰고, `main.sh`는 서브커맨드 목록을 함께 쓴다.
- 함수 위에는 하는 일을, 본문에는 단계와 "왜 이렇게 하는지"를 쓴다. 코드를 그대로 옮긴 주석은 쓰지 않는다.
- 한 줄은 120자를 넘기지 않는다. 긴 jq 필터는 변수에 여러 줄로 담는다.

## 테스트

```fish
for dir in functions/*/tests; python3 -m unittest discover -s $dir; or break; end
```

- 코드를 고친 뒤에는 위 명령과 `fish_indent --check`, `bash -n`, Swift 파일이면 `swiftc -typecheck`를 통과시킨다.
- 테스트는 네트워크와 시스템을 건드리지 않는다. `curl`, `sudo`, `launchctl` 같은 외부 명령은 `PATH` 앞에 둔 가짜 명령으로 바꾼다.
- 설치 경로와 인증서 디렉토리는 스크립트를 고쳐 쓰지 않고 환경 변수로 바꾼다
  (`COMPUTING_SETUP_NODE_BIN`, `COMPUTING_SETUP_DAGU_BIN`, `COMPUTING_SETUP_CERTIFICATES_DIR`,
  `COMPUTING_SETUP_APP_ICONS_DIR`). 이 변수들은 테스트 전용이다.
- Swift helper는 가짜 `swift`로 바꿔 `main.sh`의 흐름을 검증한다. 실제 helper로는 파일만 쓰는 서브커맨드만 실행한다.
- fish 명령은 `functions.fish`를 source해서 테스트한다. 모듈의 `main.fish`만 따로 source하면 `_shared`의 헬퍼가 없어 실패한다.
- `fish -c`는 대화형이 아니라서 로더가 `conf.d`를 건드리지 않는다. 링크 동작을 테스트할 때만 `--interactive`와 임시 `XDG_CONFIG_HOME`을 함께 쓴다.

## 앱 아이콘

`app-icons/`의 아이콘을 추가하거나 고칠 때 따른다.

- 아이콘은 Claude Design 캔버스 [App icons](https://claude.ai/artifact/DcuQUTgugaG86NyvjJRJor)
  (slug `6630fdcd-e1ca-4b01-aa85-b3ec33ff3a51`)에서 작업한다. artboard `project/<이름>.dc.html`이 `app-icons/<이름>.svg`다.
  `Main.dc.html`(base)은 몸체만 있는 빈 바탕이고, 새 아이콘은 이것을 복제해 시작한다.
- 저장소의 SVG가 원본이다. `apply-app-icons`는 캔버스를 읽지 못한다. 캔버스에서 바꾼 아이콘은 artboard를 읽어
  그 안의 `<svg>` 요소를 그대로 `app-icons/<이름>.svg`에 쓴다. 저장소에서 바꾼 아이콘은 반대로 artboard의 `<svg>`를 바꾼다.
- SVG는 `width="1024" height="1024" viewBox="0 0 1024 1024"`이고, 몸체(824×824)는 (100, 100)에 둔다. 몸체 밖은 투명하다.
  내용에 맞춰 viewBox를 줄이면 Dock에서 아이콘이 다른 앱보다 크게 보인다. 몸체 밖으로 나가는 그림은 `clipPath`로 자른다.
- 빈 요소도 `<path ...></path>`처럼 닫는 태그로 쓴다. artboard 규칙과 맞춰 캔버스와 그대로 주고받기 위해서다.
- 아이콘을 바꾸거나 더하면 테스트(`functions/app-icons/tests`)가 저장소의 모든 SVG를 렌더링해 크기를 확인한다.

## shapeflow

- 이 프로젝트는 shapeflow(Shape → Build → Close)를 따른다.
- main에서 변경을 요청받았을 때, 그것이 버그 수정 같은 작은 변경이 아니라 무엇을 만들지 정해야 하는 작업이면 바로 구현하지 않는다. Shape로 정리하고 `/shapeflow:build`를 쓰도록 권한다. 사용자가 그대로 진행하라고 하면 따른다.
- `shape/{id}/`는 진행 중인 구상이고, `shape/closed/`는 요청할 때만 읽는다.
- `build/{id}` 브랜치에서는 `shape/{id}/README.md`가 의뢰서다.
- SPEC은 `shape/`를 근거로 삼지 않는다.
