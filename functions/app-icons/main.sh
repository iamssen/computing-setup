#!/bin/bash
# app-icons/apps.json에 적은 앱마다 app-icons/<아이콘 이름>.svg를 앱 아이콘으로 적용한다.
#   main.sh apply    설정의 모든 앱에 아이콘을 적용하고 앱마다 결과를 한 줄씩 출력한다
#
# SVG 렌더링과 아이콘 비교·적용은 AppKit이 필요해서 icon.swift가 맡는다.
# 여기서는 설정을 검증하고 경로를 푼 뒤, 앱마다 PNG를 렌더링하고 적용한다.
# 한 앱이 실패해도 나머지 앱은 계속 처리하고, 하나라도 실패했으면 1로 끝난다.
set -euo pipefail
script_dir=$(dirname "${BASH_SOURCE[0]}")
source "$script_dir/../_shared/lib.sh"

helper=$script_dir/icon.swift
repo_dir=$(cd "$script_dir/../.." && pwd -P)
# 아이콘 원본(SVG), 렌더링한 PNG, 설정이 있는 디렉토리. 환경 변수는 테스트에서 경로를 바꾸는 용도로만 쓴다.
icons_dir=${COMPUTING_SETUP_APP_ICONS_DIR:-$repo_dir/app-icons}
config=$icons_dir/apps.json

# 설정은 앱 경로 → 아이콘 이름의 객체다. bash가 NUL로 나눠 읽으므로 NUL이 든 문자열은 받지 않는다.
config_filter='
  type == "object"
  and all(to_entries[];
    (.key | length > 0 and (contains("\u0000") | not))
    and (.value | type == "string" and length > 0 and (contains("\u0000") | not)))'

# 설정의 앱 경로를 절대 경로로 푼다. 절대 경로와 ~/만 받는다.
# $(...) 안에서 부르므로 실패를 직접 반환한다.
resolve_app() {
    case $1 in
        '~/'*) echo "$HOME/${1#\~/}" ;;
        /*) echo "$1" ;;
        *) return 1 ;;
    esac
}

# 아이콘 하나를 렌더링하고 적용한다. 성공하면 helper의 결과(matched | applied)를,
# 실패하면 이유를 출력한다. $(...) 안에서 부르므로 실패를 직접 반환한다.
apply_icon() {
    local app=$1 icon=$2
    local svg=$icons_dir/$icon.svg png=$icons_dir/$icon.png
    # 이름이 경로를 벗어나지 못하게 파일 이름에 쓸 수 있는 글자만 받는다.
    if [[ ! $icon =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]]; then
        echo "Invalid icon name: $icon"
        return 1
    fi
    if [[ ! -f $svg ]]; then
        echo "No icon source: $svg"
        return 1
    fi
    swift "$helper" render "$svg" "$png" 2>&1 || return
    swift "$helper" apply "$app" "$png" 2>&1 || return
}

cmd_apply() {
    (( $# == 0 )) || usage_error 'apply-app-icons'
    command -v jq > /dev/null || fail 'jq is required (brew install jq).'
    [[ -f $config ]] || fail "$config does not exist."
    if ! jq -e "$config_filter" "$config" > /dev/null 2>&1; then
        fail "$config must map app paths to icon names, like {\"~/Applications/Example.app\": \"example.com\"}."
    fi

    local -a apps=() icons=()
    local app icon
    while IFS= read -r -d '' app && IFS= read -r -d '' icon; do
        apps+=("$app")
        icons+=("$icon")
    done < <(jq -j 'to_entries[] | .key, "\u0000", .value, "\u0000"' "$config")
    if (( ${#apps[@]} == 0 )); then
        echo "No apps are listed in $config."
        return 0
    fi

    local failed=0 i path name result
    for (( i = 0; i < ${#apps[@]}; i++ )); do
        name=$(basename "${apps[i]}" .app)
        if ! path=$(resolve_app "${apps[i]}"); then
            echo "$name - failed: the app path must be absolute or start with ~/: ${apps[i]}" >&2
            failed=1
            continue
        fi
        if ! result=$(apply_icon "$path" "${icons[i]}"); then
            echo "$name - failed: $result" >&2
            failed=1
            continue
        fi
        # helper의 결과는 마지막 줄이다. 그 앞에는 swift가 컴파일 경고를 출력할 수 있다.
        case ${result##*$'\n'} in
            matched) echo "$name - up to date: ${icons[i]}" ;;
            applied) echo "$name - applied: ${icons[i]}" ;;
            *)
                echo "$name - failed: unexpected result from icon.swift: $result" >&2
                failed=1
                ;;
        esac
    done
    return "$failed"
}

main() {
    local subcommand=${1:-}
    shift || true
    case $subcommand in
        apply) cmd_apply "$@" ;;
        *) usage_error 'main.sh apply' ;;
    esac
}

main "$@"
