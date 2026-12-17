# 앱 아이콘 원본과 적용 명령을 computing-setup으로 이전 (app-icons)

computing-setup에 shapeflow를 적용합니다. 그리고 앱 아이콘을 만들고 적용하는 일을 이 저장소로 모읍니다.

- 아이콘 원본은 Figma(PIAD 프로젝트)에서 Claude Design 캔버스와 이 저장소의 SVG로 옮깁니다.
- 아이콘 적용은 mini-launch의 `Apply App Icons` 메뉴에서 이 저장소의 fish 명령으로 옮깁니다.
- 적용 설정은 `~/Apps/config.yml`의 `app_icons`에서 이 저장소로 옮깁니다.

## 배경

- 아이콘 원본은 PIAD(`~/Workspace/PIAD`)의 Figma 파일입니다. PIAD 저장소에는 Figma에서 내보낸 `icons/*.png`(1024×1024, 7개)만 있습니다.
- 앱에 아이콘을 적용하는 일은 mini-launch의 메뉴 항목 `Apply App Icons`가 맡습니다. `~/Apps/config.yml`의 `app_icons`(앱 경로 → PNG 경로)를 읽어 지금 아이콘과 비교하고, 다르면 앱을 종료한 뒤 아이콘을 적용하고 다시 실행합니다. 지금 설정에는 Duolingo 하나가 있고, PNG 경로는 PIAD를 가리킵니다.
- 그래서 아이콘을 만드는 곳(Figma), 적용 설정(`~/Apps/config.yml`), 적용 기능(mini-launch)이 세 곳에 흩어져 있습니다.

## 목표 흐름

1. Claude Design 캔버스에서 아이콘을 추가하거나 고칩니다.
2. Agent가 캔버스의 아이콘을 이 저장소의 SVG로 옮깁니다.
3. 적용할 앱을 설정에 앱 경로와 아이콘 이름으로 추가하고 `apply-app-icons`를 실행합니다. 명령이 SVG로 PNG를 만들고 앱에 적용합니다.

## 저장소별 범위

computing-setup이 주도 저장소이고 mini-launch가 동반 저장소입니다. PIAD는 이 작업에서 바꾸지 않고, SVG를 확인할 때 기준으로만 씁니다.

### computing-setup (주도)

1. **shapeflow 적용:** `AGENTS.md`에 shapeflow doctor의 현재 안내 절(`## shapeflow`)을 그대로 넣습니다. `shape/`는 이 작업으로 생깁니다.
2. **SVG 원본:** 첨부한 `.fig`에서 아이콘 7개를 `app-icons/<name>.svg`로 변환합니다. 이름은 PIAD의 PNG 이름(`calendar.google.com` 등)을 그대로 씁니다. `mini.launch` 프레임은 버립니다.
   - 변환 스크립트는 한 번만 쓰므로 결과물이 아니라 이 디렉토리의 첨부물로 둡니다.
   - 확인: 각 SVG를 1024×1024로 렌더링해 PIAD의 PNG와 픽셀을 비교하고, 둘을 나란히 놓은 이미지도 눈으로 봅니다. 안티앨리어싱 수준의 차이는 허용하고, 모양·색·위치가 다르면 고칩니다.
3. **Claude Design 캔버스:** Claude의 Design artifact로 캔버스를 하나 만듭니다. standalone claude.ai/design은 2026-12-14에 닫혔습니다. 아이콘마다 1024×1024 artboard를 두고, 그 안에 저장소의 SVG와 같은 `<svg>`를 inline으로 넣습니다.
   - 몸체만 있는 1024×1024 빈 바탕 artboard도 하나 둡니다. 새 아이콘은 이것을 복제해 시작합니다.
4. **`apply-app-icons` 명령:** 아래 "적용 명령"을 따릅니다. `~/Apps/config.yml`의 Duolingo 항목을 `app-icons/apps.json`으로 옮깁니다. `.gitignore`에 `app-icons/*.png`를 더합니다.
5. **문서:**
   - `README.md`: 명령 표에 `apply-app-icons`를 더하고, 목표 흐름·설정 형식·여백 규칙을 적은 절을 더합니다.
   - `AGENTS.md`: Swift helper에 관한 규약을 더합니다(아래 "적용 명령"). 캔버스와 SVG를 맞추는 방법도 적습니다.

### mini-launch (동반)

`Apply App Icons` 기능을 통째로 제거합니다.

- `code/src/AppIconUpdater.{h,m}`
- `code/src/main.m`: 메뉴 항목 `Apply App Icons`, Advanced의 `Open Apply App Icons Logs`, 로그(`appIconLog`) 준비, 결과 알림
- `code/src/ConfigStore.{h,m}`: `app_icons` 섹션, `appIconsAtURL:`, 기본 설정 템플릿의 `app_icons` 주석과 키
- `code/tests/tests.m`의 app_icons 테스트와, `code/test.sh`·`code/build.sh`의 소스 목록
- `README.md`의 "앱 아이콘 변경" 절, `code/SPEC.md`의 메뉴 구성·Apply App Icons·로그·파일 구성 표 항목
- 그 밖에 mini-launch의 `AGENTS.md`와 `code/AGENTS.md`가 정한 기록(`code/HISTORY.md` 등)

### `~/Apps/config.yml` (git 밖의 파일)

`app_icons` 키와 그 항목을 지웁니다. git이 기록하지 않는 파일이므로, 지우기 전의 내용을 이 의뢰서의 진행 기록에 남깁니다.

## 여백 규칙

macOS는 아이콘 이미지 전체를 아이콘 칸으로 씁니다. 그래서 이미지를 내용에 맞춰 잘라 내면 몸체가 칸을 꽉 채워 Dock의 다른 앱보다 크게 보입니다.

- 캔버스는 1024×1024이고, 몸체(둥근 사각형)는 (100, 100)에서 시작하는 824×824입니다. 몸체 바깥은 투명합니다. Figma 원본의 7개 프레임이 모두 이 위치입니다(`.fig`를 디코드해 확인함).
- SVG는 `width="1024" height="1024" viewBox="0 0 1024 1024"`로 씁니다. 내용에 맞춰 viewBox를 줄이지 않습니다.
- 몸체 밖으로 나가는 그림은 몸체 모양으로 잘라냅니다. `calendar.google.com`(834×835)과 `duolingo.com`(842×824)은 원본에서 mask로 잘려 있으므로, SVG에서는 `clipPath`로 옮깁니다.
- Claude Design artboard와 새로 만드는 아이콘도 같은 규칙을 따릅니다.

## 적용 명령

- **모듈:** `functions/app-icons/`에 `main.fish`(공개 명령 `apply-app-icons`)와 `main.sh`를 둡니다. 저장소 규약에 따라 인자 검증, 경로 상수, 설정 해석은 `main.sh`에서 합니다.
- **Swift helper:** 아이콘 적용에는 AppKit(`NSWorkspace.setIcon`)이 필요해서 bash만으로는 할 수 없습니다. 그래서 `main.sh`가 모듈 안의 Swift 파일을 서브커맨드로 실행합니다. SVG 렌더링, 아이콘 비교, 적용을 이 파일이 맡습니다.
  - `NSImage`가 SVG를 직접 읽으므로 PNG를 만들 때 외부 도구를 설치하지 않아도 됩니다. 이 Mac(macOS 27.3)에서 `NSImage`가 SVG를 `_NSSVGImageRep`로 읽어 1024px로 그리는 것을 확인했습니다.
  - 지금 `AGENTS.md`는 fish와 bash만 다룹니다. Swift helper의 역할과 실행 방법을 규약에 더합니다.
  - 테스트는 규약대로 시스템을 건드리지 않습니다. 앱을 종료하거나 아이콘을 바꾸는 부분은 가짜 helper로 바꿔 `main.sh`의 흐름만 검증합니다. 실제 적용은 Build의 확인 단계에서 Duolingo로 한 번 해 봅니다.
- **설정:** `app-icons/apps.json`에 앱 경로와 아이콘 이름만 적습니다. 경로에는 절대 경로와 `~/`를 쓸 수 있습니다. `main.sh`가 `jq`로 읽습니다.

  ```json
  {
    "~/Applications/Chrome Apps.localized/Duolingo.app": "duolingo.com"
  }
  ```

- **동작:**
  1. 설정의 각 항목에 대해 `app-icons/<name>.svg`를 1024×1024 PNG로 렌더링해 `app-icons/<name>.png`에 씁니다.
  2. mini-launch와 같은 규칙으로 비교하고 적용합니다. 지금 아이콘과 일치하면 건너뜁니다. 다르면 앱에 정상 종료를 요청하고 최대 10초 기다린 뒤 적용하고, 실행 중이던 앱은 다시 엽니다. 종료가 거부되거나 시간이 지나면 그 앱은 건너뜁니다.
  3. 결과는 앱마다 한 줄씩 터미널에 출력합니다. 하나라도 실패하면 종료 코드 1로 끝납니다.
- 알림과 날짜별 JSONL 로그는 옮기지 않습니다. 메뉴에서 실행하던 기능이 터미널 명령으로 바뀌므로, 터미널 출력이 그 역할을 합니다.
- 아이콘 비교는 지금 Finder 사용자 아이콘의 icns 데이터를 비교하고, 같지 않으면 32px·1024px 픽셀을 비교합니다. 이 방식을 Swift로 어떻게 옮길지는 Build에서 정합니다.

## 결정

- **`mini.launch` 아이콘은 버립니다.**
- **computing-setup이 주도 저장소, mini-launch가 동반 저장소입니다.**
- **명령은 저장소의 SVG를 원본으로 읽습니다.** 캔버스는 claude.ai 로그인이 있어야 읽을 수 있어서 명령이 직접 가져올 수 없습니다. 캔버스는 작업하는 곳이고, 바뀐 아이콘은 Agent가 저장소로 옮깁니다.
- **Figma 원본은 첨부물로 남깁니다.** 내보낸 `.fig`를 이 디렉토리에 두고, Figma 웹의 파일은 손대지 않습니다.
- **SVG와 설정은 저장소 루트의 `app-icons/`에 둡니다.** `dags/`처럼 명령이 읽는 데이터를 루트 디렉토리에 두는 기존 방식을 따릅니다.
- **설정은 JSON(`app-icons/apps.json`)입니다.** 이 저장소는 이미 `jq`를 쓰고, `/bin/bash` 3.2에는 YAML 해석기가 없습니다.
- **PNG는 `app-icons/<name>.png`에 만들고 git에서 뺍니다.** SVG가 원본이고 PNG는 명령의 산출물입니다.
- **캔버스에 빈 바탕 artboard를 둡니다.** 새 아이콘은 이것을 복제해 시작합니다.
- **`computing-setup` 점검과 연결하지 않습니다.** 설정과 다른 아이콘을 `computing-setup`이 안내하게 하는 것은 이번 범위에서 뺍니다.
- **PIAD를 어떻게 할지는 이 작업 밖에서 정합니다.** 이 작업이 끝나면 PIAD의 PNG와 README는 더 쓰이지 않습니다.

## 영향과 주의

- mini-launch는 `config.yml`에서 모르는 키를 무시합니다(`code/src/ConfigStore.m`의 섹션 해석에서, 등록되지 않은 키는 `continue`). 그래서 `~/Apps/config.yml`을 고치는 순서와 mini-launch를 반영하는 순서는 서로 묶이지 않습니다.
- 실행 중인 MiniLaunch는 다시 빌드하고 다시 실행해야 메뉴에서 기능이 사라집니다. 이 일은 사용자가 합니다.
- `~/Library/Logs/MiniLaunch/Apply App Icons/` 로그 폴더는 그대로 남습니다. 지울지는 사용자에게 알립니다.
- 새 명령이 만든 PNG는 Figma에서 내보낸 PNG와 픽셀이 조금 다를 수 있습니다. 그러면 처음 실행할 때 Duolingo에 아이콘이 한 번 다시 적용되고, 실행 중이었다면 앱이 재시작됩니다.
- 맥미니도 `computing-setup-deploy` DAG로 이 저장소를 받습니다. 명령은 실행할 때만 동작하므로 맥미니에는 영향이 없습니다.

## 첨부물

- `When PWA Icons Awkward on macOS Dock.fig`: PIAD의 Figma 원본(2026-12-17 내보냄). 프레임 8개 중 `mini.launch`를 뺀 7개를 옮깁니다.
- fig → SVG 변환 스크립트: Build에서 추가합니다.

## 진행 기록

- 2026-12-17: Shape 작성. 위치(`app-icons/`), 설정 형식(JSON), PNG의 git 제외, 빈 바탕 artboard, 점검 연결 제외, PIAD 처리 보류를 확정.
- 2026-12-17 Build:
  - shapeflow 안내를 `AGENTS.md`에 넣었다.
  - `fig-to-svg.mjs`로 SVG 7개를 만들었다. `NSImage`로 렌더링해 PIAD PNG와 비교하니 차이는 윤곽선의 안티앨리어싱뿐이었다
    (채널 차 최대 89/255, 평균 0.23~0.40/255, 64 넘게 다른 픽셀 329~360개). 나란히 놓은 이미지도 눈으로 확인했다.
    7개 아이콘의 몸체 경로는 모두 같다.
  - 빈 요소를 `<path ...></path>`로 닫게 바꿨다. artboard 규칙("close every non-void element")과 맞춰 캔버스와 SVG를 그대로 주고받기 위해서다.
  - 캔버스 [App icons](https://claude.ai/artifact/DcuQUTgugaG86NyvjJRJor)(slug `6630fdcd-e1ca-4b01-aa85-b3ec33ff3a51`)를 만들었다.
    artboard 8개(base와 아이콘 7개)이고 회색 바탕 위에 저장소의 `<svg>`를 그대로 넣었다. 동기화 규칙을 적은 메모도 두었다.
    built-in browser가 claude.ai에 로그인되어 있지 않아 캔버스 화면은 확인하지 못했다.
  - `apply-app-icons`: `main.sh`는 `swift icon.swift`로 helper를 실행한다(컴파일하지 않음, 시작 0.25초).
    아이콘 비교에 필요한 resource fork는 Resource Manager API 대신 형식을 직접 읽는다.
    helper는 1024×1024가 아닌 SVG를 거부해 여백 규칙을 지킨다.
  - mini-launch `build/app-icons`에서 기능을 제거하고 `code/test.sh`, `code/build.sh`를 통과했다. `build.sh`가 `dist/MiniLaunch.app`을
    새로 만들었고, 실행 중인 MiniLaunch(11:12부터 실행)는 다시 시작하지 않았다.
  - `~/Apps/config.yml`에서 지운 내용:

    ```yaml
    app_icons:
      "~/Applications/Chrome Apps.localized/Duolingo.app": "~/Workspace/PIAD/icons/duolingo.com.png"
    ```

  - Duolingo에 실제로 적용해 봤다. 커스텀 아이콘이 없던 상태에서 `applied`, 다시 실행하면 `up to date`.
    resource fork에서 icns(152,964바이트)를 읽는 것을 따로 확인했다.
    Duolingo를 열고 아이콘을 지운 뒤 실행하면 앱을 종료하고 적용한 뒤 다시 열었다(약 2초). 시험 뒤 Duolingo는 다시 종료했다.

## 종결 메모

- 의뢰서와 달라진 점: SVG의 빈 요소를 닫는 태그로 쓰기로 했다(Build 기록 참고). 이 규칙은 `AGENTS.md`의 "앱 아이콘" 절에 있다.
- PIAD: 2026-12-17 종결할 때 사용자가 GitHub 저장소 `iamssen/PIAD`를 archive하고 `~/Workspace/PIAD`를 지우기로 했다.
- 반영: computing-setup은 2026-12-17 종결. mini-launch도 같은 날 `shape/closed/2026-12-17-app-icons`로 반영했다.
