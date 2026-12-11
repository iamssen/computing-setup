#!/opt/homebrew/bin/fish
# CodexBar의 External event hook으로 등록해서, 이벤트를 `pushover system "<메시지>"`로 아이폰에 보낸다.
# CodexBar 설정 > Hooks에서 executable을 이 파일의 절대 경로로, arguments는 비워 둔다.
# 이벤트 내용은 CodexBar가 넘기는 CODEXBAR_* 환경 변수에서 읽는다. stdin의 JSON은 같은 내용이라 읽지 않는다.
# CodexBar는 PATH를 거의 넘기지 않으므로 shebang에 fish의 절대 경로를 쓴다.
#
# 리셋 알림은 그 window에서 quota_low나 quota_reached가 있었을 때만 보낸다.
# quota_low는 알림 없이 표시 파일만 남기고, 리셋을 알아챈 쪽이 그 파일을 확인한 뒤 지운다.
#
# 리셋은 두 경로로 알아챈다. 먼저 온 쪽이 표시 파일을 지우므로 알림은 한 번만 간다.
# - quota_reset: CodexBar가 리셋을 판정해서 보낸다. CodexBar 0.85.0은 resetsAt을 읽지 못하면 session 리셋을 보내지 않는다.
# - usage_updated: 조회할 때마다 오는 값을 표시할 때의 값과 비교한다.
#   양쪽에 리셋 시각이 있으면 리셋 시각이 뒤로 넘어갔을 때 리셋으로 본다. 그대로면 사용량이 낮게 나와도 조회 오류로 본다.
#   어느 한쪽에 없으면 사용량이 크게 낮아졌을 때 리셋으로 본다. window 안에서 사용량은 줄지 않기 때문이다.

# conf.d 링크 여부와 상관없이 pushover를 쓸 수 있도록 로더를 직접 읽는다.
source (path dirname (path resolve (status filename)))/functions.fish
or exit

# 표시 파일을 두는 디렉토리. 변수는 테스트 전용이다.
set -g state_dir $HOME/.local/state/computing-setup/codexbar
if test -n "$COMPUTING_SETUP_CODEXBAR_STATE_DIR"
    set state_dir $COMPUTING_SETUP_CODEXBAR_STATE_DIR
end
# window별 windowMinutes. 이벤트에 windowMinutes가 없을 때 window 이름으로 정한다.
set -g session_window_minutes 300
set -g weekly_window_minutes 10080
# 표시가 남은 뒤 windowMinutes에 이만큼(초)을 더한 시간이 지나서 알아챈 리셋은 이전 window의 표시로 보고 무시한다.
# CodexBar가 리셋을 늦게 알아채는 경우를 위한 여유다.
set -g stale_grace_seconds 3600
# usage_updated의 사용량(0...1)이 표시할 때보다 이만큼 이상 낮으면 리셋으로 본다. 조회 값의 흔들림을 넘는 크기로 둔다.
set -g reset_drop 0.1
# 리셋 시각이 표시할 때보다 이만큼(초)을 넘게 뒤로 가면 다음 window로 본다. 조회마다 생기는 오차를 넘는 크기로 둔다.
set -g reset_at_tolerance_seconds 1800

# 제공자 이름의 첫 글자를 대문자로 바꾼다(claude → Claude). 이름이 없으면 Unknown이다.
function provider_label
    set -l name $CODEXBAR_PROVIDER
    test -n "$name"; or set name unknown
    printf '%s%s' (string sub --length 1 -- $name | string upper) (string sub --start 2 -- $name)
end

# 0...1 비율을 정수 퍼센트 문자열로 바꾼다(0.42 → 42%).
function percent_label --argument-names value
    awk -v value="$value" 'BEGIN { printf "%.0f%%", value * 100 }'
end

# 값이 0 이상의 숫자(0.42, 1 등)인지 확인한다.
function is_fraction --argument-names value
    string match --quiet --regex '\A([0-9]+\.?[0-9]*|\.[0-9]+)\z' -- "$value"
end

# UTC ISO 8601 시각을 epoch 초로 바꾼다. 소수 초가 붙어 있으면 버린다.
function iso_to_epoch --argument-names iso
    set iso (string replace --regex '\..*' '' -- "$iso" | string replace --regex 'Z$' '')
    date -j -u -f '%Y-%m-%dT%H:%M:%S' "$iso" +%s 2>/dev/null
end

# UTC ISO 8601 시각을 로컬 시각(MM-DD HH:MM)으로 바꾼다.
function local_time_label --argument-names iso
    set -l epoch (iso_to_epoch "$iso")
    or return 1
    date -r $epoch '+%m-%d %H:%M'
end

# 제공자와 window(session, weekly 등)별 표시 파일 경로를 돌려준다.
# window 이름은 quota_low, quota_reached, quota_reset이 넘기는 CODEXBAR_WINDOW와 같아야 한다.
function marker_path --argument-names window
    test -n "$window"; or set window default
    set -l provider $CODEXBAR_PROVIDER
    test -n "$provider"; or set provider unknown
    printf '%s/low-%s-%s' $state_dir $provider (string replace --all --regex '[/ ]' _ -- $window)
end

# window의 windowMinutes를 출력한다. 이벤트가 넘긴 값($minutes)이 있으면 그것을 쓰고, 알 수 없으면 아무것도 출력하지 않는다.
function window_minutes --argument-names window minutes
    if test -n "$minutes"
        echo $minutes
        return
    end
    # 기본 window의 이름은 CodexBar가 영어 소문자(session, weekly)로 넘긴다. 다른 표기가 와도 맞도록 소문자로 비교한다.
    switch (string lower -- "$window")
        case session 세션
            echo $session_window_minutes
        case weekly 주간
            echo $weekly_window_minutes
    end
end

# 사용량이 높아졌다는 표시를 남긴다. 표시 파일의 첫 줄에는 그때의 사용량을, 둘째 줄에는 리셋 시각(epoch 초)을 적는다.
# 리셋 시각이 없거나 읽을 수 없으면 둘째 줄을 비운다. 파일의 수정 시각은 표시한 시각으로 쓴다.
function mark_low
    set -l reset_epoch
    if test -n "$CODEXBAR_RESET_AT"
        set reset_epoch (iso_to_epoch $CODEXBAR_RESET_AT)
    end
    mkdir -p $state_dir
    or return
    printf '%s\n%s\n' "$CODEXBAR_USAGE_PERCENT" "$reset_epoch" >(marker_path "$CODEXBAR_WINDOW")
end

# 표시($window)가 있고 지금 window의 것이면 지우고 성공을 돌려준다. 표시가 없거나 오래됐으면 지우고 실패를 돌려준다.
# $event_minutes는 이벤트가 넘긴 windowMinutes다.
function consume_low_mark --argument-names window event_minutes
    set -l marker (marker_path "$window")
    test -f $marker
    or return 1

    set -l marked_epoch (stat -f %m $marker)
    or return 1
    rm -f $marker
    or return 1

    # 리셋을 놓친 채 남은 표시가 다음 window의 리셋에 알림을 보내지 않도록 한다.
    # 표시는 window 안에서 남으므로 그 window의 리셋은 표시 후 windowMinutes 안에 온다. 그보다 한참 늦으면 이전 window의 표시다.
    # windowMinutes를 모르면 거르지 않고 보낸다. 알림을 빠뜨리는 것보다 한 번 더 보내는 편이 낫다.
    set -l minutes (window_minutes "$window" "$event_minutes")
    string match --quiet --regex '\A[0-9]+\z' -- "$minutes"
    or return 0
    test (date +%s) -le (math "$marked_epoch + $minutes * 60 + $stale_grace_seconds")
end

# 표시($window)가 있고 지금 값(사용량 $current, 리셋 시각 $current_reset)으로 보아 리셋됐으면 성공을 돌려준다.
function reset_detected --argument-names window current current_reset
    set -l marker (marker_path $window)
    test -f $marker
    or return 1

    # 리셋 시각은 사용량보다 확실한 근거이므로, 표시와 이벤트 양쪽에 있으면 이것만으로 판정한다.
    set -l marked_reset (sed -n 2p $marker)
    set -l current_epoch
    if test -n "$current_reset"
        set current_epoch (iso_to_epoch $current_reset)
    end
    if test -n "$marked_reset"; and test -n "$current_epoch"
        test $current_epoch -gt (math "$marked_reset + $reset_at_tolerance_seconds")
        return
    end

    # 표시에 사용량이 없으면(예전 형식) 판정하지 않고 quota_reset을 기다린다.
    set -l marked (head -n 1 $marker)
    is_fraction "$marked"
    and is_fraction "$current"
    or return 1
    awk -v marked="$marked" -v current="$current" -v drop="$reset_drop" \
        'BEGIN { exit !(current <= marked - drop) }'
end

# 이벤트 종류에 따라 한 줄 메시지를 만든다.
function build_message
    set -l event $CODEXBAR_EVENT
    test -n "$event"; or set event unknown
    set -l provider (provider_label)

    # window 이름(session, weekly 등)은 있을 때만 덧붙인다.
    set -l subject $provider
    if test -n "$CODEXBAR_WINDOW"
        set subject "$subject $CODEXBAR_WINDOW"
    end

    set -l message
    switch $event
        case quota_low
            set -l usage '?'
            if test -n "$CODEXBAR_USAGE_PERCENT"
                set usage (percent_label $CODEXBAR_USAGE_PERCENT)
            end
            set message "$subject quota at $usage"
        case quota_reached
            set message "$subject quota reached"
        case quota_reset
            set message "$subject quota reset"
        case provider_unavailable
            set -l detail $CODEXBAR_STATUS
            test -n "$detail"; or set detail unknown
            set message "$provider outage: $detail"
        case provider_recovered
            set message "$provider recovered"
        case refresh_failed
            set -l detail $CODEXBAR_STATUS
            test -n "$detail"; or set detail error
            set message "$provider refresh failed: $detail"
        case '*'
            set message "$provider event: $event"
    end

    # 리셋 시각은 아직 오지 않은 리셋을 기다리는 이벤트에만 붙인다.
    if contains -- $event quota_low quota_reached; and test -n "$CODEXBAR_RESET_AT"
        set -l reset_label (local_time_label $CODEXBAR_RESET_AT)
        or set reset_label $CODEXBAR_RESET_AT
        set message "$message (resets $reset_label)"
    end

    printf '%s' $message
end

# usage_updated로 session(primary)과 weekly(secondary)의 리셋을 판정하고, 리셋된 window마다 알림을 보낸다.
# CodexBar는 primary를 session, secondary를 weekly 표시와 같은 window로 다룬다.
function handle_usage_updated
    set -l provider (provider_label)

    if reset_detected session "$CODEXBAR_USAGE_PERCENT" "$CODEXBAR_RESET_AT"
        and consume_low_mark session "$CODEXBAR_WINDOW_MINUTES"
        pushover system "$provider session quota reset"
        or return
    end
    if reset_detected weekly "$CODEXBAR_SECONDARY_USAGE_PERCENT" "$CODEXBAR_SECONDARY_RESET_AT"
        and consume_low_mark weekly "$CODEXBAR_SECONDARY_WINDOW_MINUTES"
        pushover system "$provider weekly quota reset"
        or return
    end
end

function main
    switch "$CODEXBAR_EVENT"
        case quota_low
            mark_low
            return
        case quota_reached
            mark_low
            or return
        case quota_reset
            consume_low_mark "$CODEXBAR_WINDOW" "$CODEXBAR_WINDOW_MINUTES"
            or return 0
        case usage_updated
            # 사용량 알림은 보내지 않고 리셋 판정에만 쓴다.
            handle_usage_updated
            return
    end

    # 메시지에 줄바꿈이 있어도 하나의 인자로 넘긴다.
    set -l message (build_message | string collect)
    pushover system "$message"
end

main
