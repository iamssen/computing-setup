# CodexBar 설치

- Claude 사용량 소스는 `CLI(PTY)`로 둔다.
- 터미널에서 `CLAUDE_CODE_OAUTH_TOKEN`을 뺀 채 로그인한다.
  ```fish
  env -u CLAUDE_CODE_OAUTH_TOKEN claude auth login
  ```
- Hook 연결은 [CodexBar-pushover 알림](../integrations/CodexBar-pushover%20알림.md)에 있다.

# Claude 사용량을 못 가져올 때

`CLI(PTY)` 소스는 `~/Library/Application Support/CodexBar/ClaudeProbe`에서 `claude`를 띄우고 `/usage` 화면을 읽는다.

- fish 설정(`config.fish`)의 환경 변수는 전달되지 않는다.
  - CodexBar는 GUI 앱이라 셸 설정을 읽지 않는다. `CLAUDE_CODE_OAUTH_TOKEN`을 설정해 두어도 CodexBar의 `claude`는 그 토큰을 쓰지 않는다.
- `claude setup-token`으로 만든 토큰으로는 사용량을 읽을 수 없다.
  - 추론 권한(`user:inference`)만 있어서, 사용량 API가 `403 oauth_scope_insufficient (user:profile)`를 돌려준다.
- 그래서 `claude auth login`으로 키체인에 로그인 정보가 있어야 한다.
  - 키체인이 비어 있으면 `/usage`에 "Not logged in"이 뜨고, 플랜 사용량 없이 세션 비용만 나온다.

로그인 상태 확인:

```fish
env -u CLAUDE_CODE_OAUTH_TOKEN claude auth status
```

# 로그인 정보

- 저장 위치: 로그인 키체인(`~/Library/Keychains/login.keychain-db`)의 `Claude Code-credentials` 항목
  - 파일(`~/.claude/.credentials.json`)은 키체인이 없는 Linux에서만 쓴다.
- 유효기간
  - 액세스 토큰은 몇 시간 뒤 만료되지만 `claude`가 리프레시 토큰으로 자동 갱신한다.
  - CodexBar가 주기적으로 `claude`를 띄우므로 로그아웃, 세션 취소, 비밀번호 변경이 없으면 계속 유지된다.
  - `setup-token` 토큰은 1년짜리 고정 토큰이다.
