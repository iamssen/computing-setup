# Pushover로 아이폰에 알림을 보내는 pushover 명령.
#   pushover [options] <channel> "message"
#   pushover --cancel-tag <tag> <channel>
# 채널별 앱 토큰은 PUSHOVER_CHANNEL_<대문자 채널>, 수신자는 PUSHOVER_USER에서 읽는다.
# 옵션은 channel 앞에만 둔다. channel에서 옵션 해석을 멈추므로 message가 '-'로 시작해도 그대로 보낸다.
# 옵션 없이 부르는 호출(pushover <channel> "message")의 검증과 요청 내용은 옵션을 더하기 전과 같다.
function pushover --description 'Send a message using PUSHOVER_CHANNEL_<ID>'
    set -l usage 'Usage: pushover [options] <channel> "message"' \
        '       pushover --cancel-tag <tag> <channel>' \
        'Options: --priority N, --title T, --url URL, --url-title T,' \
        '         --retry S, --expire S, --tags T (--priority 2 only)'

    # 1. 도움말은 인자가 그것 하나일 때만 보여준다.
    if test (count $argv) -eq 1; and contains -- "$argv[1]" -h --help
        printf '%s\n' $usage 'Uses PUSHOVER_USER and PUSHOVER_CHANNEL_<UPPERCASE_CHANNEL>.'
        return 0
    end

    # 2. 옵션을 읽는다. 첫 번째 비옵션 인자(channel)에서 멈춘다.
    argparse --name pushover --stop-nonopt 'priority=' 'title=' 'url=' 'url-title=' \
        'retry=' 'expire=' 'tags=' 'cancel-tag=' -- $argv
    or return 2

    # 3. 모드별로 인자 수와 값을 검증한다.
    set -l send_options priority title url url_title retry expire tags
    if set -q _flag_cancel_tag
        if test (count $argv) -ne 1
            printf '%s\n' $usage >&2
            return 2
        end
        for name in $send_options
            if set -q _flag_$name
                echo 'pushover: --cancel-tag cannot be combined with message options.' >&2
                return 2
            end
        end
        if not string match --quiet --regex '\A[A-Za-z0-9_.:-]{1,100}\z' -- "$_flag_cancel_tag"
            echo 'pushover: tag must contain 1 to 100 letters, digits, or _ . : - characters.' >&2
            return 2
        end
    else if test (count $argv) -ne 2
        printf '%s\n' $usage >&2
        return 2
    end
    if not string match --quiet --regex '\A[a-z][a-z0-9_]*\z' -- "$argv[1]"
        echo 'pushover: channel must start with a lowercase letter' \
            'and contain only lowercase letters, digits, or underscores.' >&2
        return 2
    end
    if not set -q _flag_cancel_tag
        if test -z "$argv[2]"; or test (string length -- "$argv[2]") -gt 1024
            echo 'pushover: message must contain 1 to 1024 characters.' >&2
            return 2
        end

        # emergency(priority 2)는 Pushover API가 retry와 expire를 요구하고, tags는 emergency의 receipt에 붙는다.
        if set -q _flag_priority; and not contains -- "$_flag_priority" -2 -1 0 1 2
            echo 'pushover: --priority must be one of -2, -1, 0, 1, 2.' >&2
            return 2
        end
        if test "$_flag_priority" = 2
            if not string match --quiet --regex '\A[0-9]+\z' -- "$_flag_retry"; or test "$_flag_retry" -lt 30
                echo 'pushover: --priority 2 requires --retry of at least 30 seconds.' >&2
                return 2
            end
            if not string match --quiet --regex '\A[0-9]+\z' -- "$_flag_expire"; or test "$_flag_expire" -gt 10800
                echo 'pushover: --priority 2 requires --expire of at most 10800 seconds.' >&2
                return 2
            end
        else if set -q _flag_retry; or set -q _flag_expire; or set -q _flag_tags
            echo 'pushover: --retry, --expire, and --tags require --priority 2.' >&2
            return 2
        end
        if set -q _flag_tags; and not string match --quiet --regex '\A[A-Za-z0-9_.:,-]{1,100}\z' -- "$_flag_tags"
            echo 'pushover: tags must contain 1 to 100 letters, digits, or _ . : , - characters.' >&2
            return 2
        end
        if set -q _flag_url_title; and not set -q _flag_url
            echo 'pushover: --url-title requires --url.' >&2
            return 2
        end
        # Pushover API의 길이 제한이다.
        for limit in title:250 url:512 url_title:100
            set -l name (string split : -- $limit)
            set -l flag _flag_$name[1]
            if set -q $flag; and test (string length -- "$$flag") -gt $name[2]
                set -l option (string replace _ - -- $name[1])
                printf 'pushover: --%s must contain at most %s characters.\n' $option $name[2] >&2
                return 2
            end
        end
    end

    # 4. 채널 이름으로 토큰 변수를 찾고, 필요한 설정과 도구가 있는지 확인한다.
    set -l token_key PUSHOVER_CHANNEL_(string upper -- "$argv[1]")
    for key in PUSHOVER_USER $token_key
        if not set -q $key; or test -z "$$key"
            printf 'pushover: set %s before sending a message.\n' "$key" >&2
            return 2
        end
    end
    for dependency in curl jq
        if not command -sq $dependency
            printf 'pushover: %s is required.\n' "$dependency" >&2
            return 1
        end
    end

    # 5. 요청을 만든다. 주지 않은 옵션의 필드는 넣지 않는다.
    set -l fields --data-urlencode "token=$$token_key"
    set -l endpoint https://api.pushover.net/1/messages.json
    if set -q _flag_cancel_tag
        set endpoint https://api.pushover.net/1/receipts/cancel_by_tag/$_flag_cancel_tag.json
    else
        set -a fields --data-urlencode "user=$PUSHOVER_USER" --data-urlencode "message=$argv[2]"
        for name in $send_options
            set -l flag _flag_$name
            if set -q $flag
                set -a fields --data-urlencode "$name=$$flag"
            end
        end
    end

    # 6. 보낸다. Dagu의 로컬 명령 제한 시간(30초) 안에 끝나도록 시간을 제한한다.
    # 여기서는 재시도하지 않는다. 재시도는 호출하는 쪽이 맡고, 이미 접수된 메시지를 다시 보내면 중복된다.
    set -l response (command curl --silent --show-error --fail-with-body \
        --connect-timeout 5 --max-time 20 $fields $endpoint)
    set -l request_status $status

    # 7. 전송과 API 응답이 모두 성공이어야 성공이다.
    if test $request_status -eq 0
        if printf '%s\n' $response | command jq -e '.status == 1' >/dev/null 2>&1
            return 0
        end
    end

    # 8. 실패했다면 API가 알려준 오류를 보여주고, curl의 종료 코드가 있으면 그대로 돌려준다.
    set -l errors (printf '%s\n' $response | command jq -r '.errors[]? | select(type == "string")' 2>/dev/null)
    if test (count $errors) -gt 0
        printf 'pushover: %s\n' $errors >&2
    else
        echo 'pushover: message delivery failed or the API returned an invalid response.' >&2
    end
    if test $request_status -ne 0
        return $request_status
    end
    return 1
end
