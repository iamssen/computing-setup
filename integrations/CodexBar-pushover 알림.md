# 적합한 환경 

CodexBar에서 보내는 알림이기 때문에 맥북같이 잠자기 상태가 될 수 있는 기기는 알림을 놓칠 가능성이 생긴다.

- 맥미니 서버에 CodexBar 설치 (CodexBar → )
- Claude의 경우 사용량 소스를 `CLI(PTY)`로 변경
  - 로그인과 문제 해결은 [setup/CodexBar.md](../setup/CodexBar.md)
- Hook 설정에서 `computing-setup/codexbar-hook.fish` 파일 연결
  - 이벤트는 `quota_reached`, `quota_reset`, `quota_low`, `usage_updated` 네 개를 연결한다
  - `quota_low`는 알림을 보내지 않고, 이후 리셋 알림을 보낼지 정하는 데만 쓴다
  - `usage_updated`는 알림을 보내지 않고, `quota_reset`이 오지 않을 때 리셋 시각이나 사용량 변화로 리셋을 알아채는 데만 쓴다