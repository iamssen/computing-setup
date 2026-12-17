# 앱 아이콘 적용 명령. 실제 작업은 main.sh와 icon.swift가 한다.
set -l script (status dirname)/main.sh

function apply-app-icons --description 'Apply the icons listed in app-icons/apps.json to their apps' \
    --inherit-variable script
    /bin/bash "$script" apply $argv | _computing_setup_format
    return $pipestatus[1]
end
