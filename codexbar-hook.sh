#!/bin/bash
# CodexBar의 External event hook으로 등록해서, 이벤트를 `pushover system "<메시지>"`로 아이폰에 보낸다.
# CodexBar 설정 > Hooks에서 executable을 이 파일의 절대 경로로, arguments는 비워 둔다.
# 이벤트 내용은 CodexBar가 넘기는 CODEXBAR_* 환경 변수에서 읽는다. stdin의 JSON은 같은 내용이라 읽지 않는다.
#
# 리셋 알림은 그 window에서 quota_low나 quota_reached가 있었을 때만 보낸다.
# quota_low는 알림 없이 표시 파일만 남기고, 리셋을 알아챈 쪽이 그 파일을 확인한 뒤 지운다.
#
# 리셋은 두 경로로 알아챈다. 먼저 온 쪽이 표시 파일을 지우므로 알림은 한 번만 간다.
# - quota_reset: CodexBar가 리셋을 판정해서 보낸다. CodexBar 0.85.0은 resetsAt을 읽지 못하면 session 리셋을 보내지 않는다.
# - usage_updated: 조회할 때마다 오는 사용량이 표시할 때보다 크게 낮아지면 리셋으로 본다.
#   window 안에서 사용량은 줄지 않으므로 resetsAt 없이도 판정할 수 있다.
#
# 리셋 시각(CODEXBAR_RESET_AT)은 메시지에 덧붙이는 데만 쓰고, 알림을 보낼지 정하는 데는 쓰지 않는다.
set -euo pipefail

# CodexBar는 PATH를 거의 넘기지 않으므로 fish를 절대 경로로 찾는다. 변수는 테스트 전용이다.
FISH_BIN=${COMPUTING_SETUP_FISH:-/opt/homebrew/bin/fish}
LOADER="$(cd "$(dirname "$0")" && pwd)/functions.fish"
# 표시 파일을 두는 디렉토리. 변수는 테스트 전용이다.
STATE_DIR=${COMPUTING_SETUP_CODEXBAR_STATE_DIR:-$HOME/.local/state/computing-setup/codexbar}
# window별 windowMinutes. 이벤트에 windowMinutes가 없을 때 window 이름으로 정한다.
SESSION_WINDOW_MINUTES=300
WEEKLY_WINDOW_MINUTES=10080
# 표시가 남은 뒤 windowMinutes에 이만큼(초)을 더한 시간이 지나서 알아챈 리셋은 이전 window의 표시로 보고 무시한다.
# CodexBar가 리셋을 늦게 알아채는 경우를 위한 여유다.
STALE_GRACE_SECONDS=3600
# usage_updated의 사용량(0...1)이 표시할 때보다 이만큼 이상 낮으면 리셋으로 본다. 조회 값의 흔들림을 넘는 크기로 둔다.
RESET_DROP=0.1

# 제공자 이름의 첫 글자를 대문자로 바꾼다(claude → Claude).
provider_label() {
  local name=$1
  printf '%s%s' "$(printf '%s' "${name:0:1}" | tr '[:lower:]' '[:upper:]')" "${name:1}"
}

# 0...1 비율을 정수 퍼센트 문자열로 바꾼다(0.42 → 42%).
percent_label() {
  awk -v value="$1" 'BEGIN { printf "%.0f%%", value * 100 }'
}

# 값이 0 이상의 숫자(0.42, 1 등)인지 확인한다.
is_fraction() {
  case "$1" in
    '' | . | *[!0-9.]* | *.*.*) return 1 ;;
  esac
}

# UTC ISO 8601 시각을 epoch 초로 바꾼다. 소수 초가 붙어 있으면 버린다.
iso_to_epoch() {
  local iso=${1%%.*}
  iso=${iso%Z}
  date -j -u -f '%Y-%m-%dT%H:%M:%S' "$iso" +%s 2>/dev/null
}

# UTC ISO 8601 시각을 로컬 시각(MM-DD HH:MM)으로 바꾼다.
local_time_label() {
  local epoch
  epoch=$(iso_to_epoch "$1") || return 1
  date -r "$epoch" '+%m-%d %H:%M'
}

# 제공자와 window(session, weekly 등)별 표시 파일 경로를 돌려준다.
# window 이름은 quota_low, quota_reached, quota_reset이 넘기는 CODEXBAR_WINDOW와 같아야 한다.
marker_path() {
  local window=${1:-default}
  window=$(printf '%s' "$window" | tr '/ ' '__')
  printf '%s/low-%s-%s' "$STATE_DIR" "${CODEXBAR_PROVIDER:-unknown}" "$window"
}

# window의 windowMinutes를 출력한다. 이벤트가 넘긴 값($2)이 있으면 그것을 쓰고, 알 수 없으면 아무것도 출력하지 않는다.
window_minutes() {
  if [ -n "${2:-}" ]; then
    printf '%s' "$2"
    return
  fi
  # 기본 window의 이름은 CodexBar가 영어 소문자(session, weekly)로 넘긴다. 다른 표기가 와도 맞도록 소문자로 비교한다.
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    session | 세션) printf '%s' "$SESSION_WINDOW_MINUTES" ;;
    weekly | 주간) printf '%s' "$WEEKLY_WINDOW_MINUTES" ;;
  esac
}

# 사용량이 높아졌다는 표시를 남긴다. 표시 파일에는 그때의 사용량을 적고, 파일의 수정 시각을 표시한 시각으로 쓴다.
mark_low() {
  mkdir -p "$STATE_DIR"
  printf '%s\n' "${CODEXBAR_USAGE_PERCENT:-}" >"$(marker_path "${CODEXBAR_WINDOW:-}")"
}

# 표시($1 window)가 있고 지금 window의 것이면 지우고 성공을 돌려준다. 표시가 없거나 오래됐으면 지우고 실패를 돌려준다.
# $2는 이벤트가 넘긴 windowMinutes다.
consume_low_mark() {
  local marker
  marker=$(marker_path "$1")
  [ -f "$marker" ] || return 1

  local marked_epoch
  marked_epoch=$(stat -f %m "$marker") || return 1
  rm -f "$marker"

  # 리셋을 놓친 채 남은 표시가 다음 window의 리셋에 알림을 보내지 않도록 한다.
  # 표시는 window 안에서 남으므로 그 window의 리셋은 표시 후 windowMinutes 안에 온다. 그보다 한참 늦으면 이전 window의 표시다.
  # windowMinutes를 모르면 거르지 않고 보낸다. 알림을 빠뜨리는 것보다 한 번 더 보내는 편이 낫다.
  local minutes
  minutes=$(window_minutes "$1" "${2:-}")
  case "$minutes" in
    '' | *[!0-9]*) return 0 ;;
  esac
  if [ "$(date +%s)" -gt $((marked_epoch + minutes * 60 + STALE_GRACE_SECONDS)) ]; then
    return 1
  fi
  return 0
}

# 표시($1 window)가 있고 지금 사용량($2)이 표시할 때보다 RESET_DROP 이상 낮으면 성공을 돌려준다.
# 표시에 사용량이 없으면(예전 형식) 판정하지 않고 quota_reset을 기다린다.
usage_dropped() {
  local marker current=$2
  marker=$(marker_path "$1")
  [ -f "$marker" ] || return 1

  local marked
  marked=$(head -n 1 "$marker")
  is_fraction "$marked" || return 1
  is_fraction "$current" || return 1
  awk -v marked="$marked" -v current="$current" -v drop="$RESET_DROP" \
    'BEGIN { exit !(current <= marked - drop) }'
}

# 이벤트 종류에 따라 한 줄 메시지를 만든다.
build_message() {
  local event=${CODEXBAR_EVENT:-unknown}
  local provider
  provider=$(provider_label "${CODEXBAR_PROVIDER:-unknown}")

  # window 이름(session, weekly 등)은 있을 때만 덧붙인다.
  local subject=$provider
  if [ -n "${CODEXBAR_WINDOW:-}" ]; then
    subject="$subject ${CODEXBAR_WINDOW}"
  fi

  local usage=''
  if [ -n "${CODEXBAR_USAGE_PERCENT:-}" ]; then
    usage=$(percent_label "$CODEXBAR_USAGE_PERCENT")
  fi

  local reset=''
  if [ -n "${CODEXBAR_RESET_AT:-}" ]; then
    reset=$(local_time_label "$CODEXBAR_RESET_AT") || reset=$CODEXBAR_RESET_AT
  fi

  local message
  case "$event" in
    quota_low) message="$subject quota at ${usage:-?}" ;;
    quota_reached) message="$subject quota reached" ;;
    quota_reset) message="$subject quota reset" ;;
    provider_unavailable) message="$provider outage: ${CODEXBAR_STATUS:-unknown}" ;;
    provider_recovered) message="$provider recovered" ;;
    refresh_failed) message="$provider refresh failed: ${CODEXBAR_STATUS:-error}" ;;
    *) message="$provider event: $event" ;;
  esac

  # 리셋 시각은 아직 오지 않은 리셋을 기다리는 이벤트에만 붙인다.
  case "$event" in
    quota_low | quota_reached)
      if [ -n "$reset" ]; then
        message="$message (resets $reset)"
      fi
      ;;
  esac

  printf '%s' "$message"
}

# pushover로 메시지를 보낸다.
# pushover는 fish 함수라서 fish로 부른다. conf.d 링크 여부와 상관없이 동작하도록 로더를 직접 읽는다.
# 메시지는 인자로 넘겨 fish 코드에 끼워 넣지 않는다.
send() {
  "$FISH_BIN" -c 'source $argv[1]; and pushover system $argv[2]' "$LOADER" "$1"
}

# usage_updated로 session(primary)과 weekly(secondary)의 리셋을 판정하고, 리셋된 window마다 알림을 보낸다.
# CodexBar는 primary를 session, secondary를 weekly 표시와 같은 window로 다룬다.
handle_usage_updated() {
  local provider
  provider=$(provider_label "${CODEXBAR_PROVIDER:-unknown}")

  if usage_dropped session "${CODEXBAR_USAGE_PERCENT:-}" &&
    consume_low_mark session "${CODEXBAR_WINDOW_MINUTES:-}"; then
    send "$provider session quota reset"
  fi
  if usage_dropped weekly "${CODEXBAR_SECONDARY_USAGE_PERCENT:-}" &&
    consume_low_mark weekly "${CODEXBAR_SECONDARY_WINDOW_MINUTES:-}"; then
    send "$provider weekly quota reset"
  fi
}

main() {
  case "${CODEXBAR_EVENT:-}" in
    quota_low)
      mark_low
      return
      ;;
    quota_reached) mark_low ;;
    quota_reset)
      consume_low_mark "${CODEXBAR_WINDOW:-}" "${CODEXBAR_WINDOW_MINUTES:-}" || return 0
      ;;
    usage_updated)
      # 사용량 알림은 보내지 않고 리셋 판정에만 쓴다.
      handle_usage_updated
      return
      ;;
  esac

  local message
  message=$(build_message) || return
  send "$message"
}

main "$@"
