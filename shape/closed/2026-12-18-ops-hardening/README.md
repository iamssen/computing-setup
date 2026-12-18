# pushover 옵션 추가 (ops-hardening, 동반)

- 주도 저장소: market, shape id `ops-hardening`
- 의도·결정·진행 기록은 주도 저장소의 의뢰서에 있습니다.

## 이 저장소에서 바꾸는 범위

- `functions/pushover/main.fish`: channel 앞에 두는 옵션(`--priority`, `--title`, `--url`, `--url-title`, `--retry`, `--expire`, `--tags`)과 tag로 emergency 반복을 취소하는 `--cancel-tag`를 더합니다. 옵션 없이 부르는 기존 호출(`pushover <channel> "message"`)의 동작은 바꾸지 않습니다.
- `functions/pushover/tests/test_send.py`: 옵션과 취소 Test를 더합니다.
- `README.md`: 명령 표의 사용법을 갱신합니다.
