# pm2 daemon을 Dagu로만 띄우게 하는 pm2 wrapper. 보조 작업은 main.sh가 한다.
# macOS는 Dropbox 같은 보호 폴더의 접근 권한을 프로세스를 띄운 앱 기준으로 판정한다.
# 셸에서 daemon을 띄우면 앱들이 그 셸(SSH, Terminal)의 권한으로 돌기 때문에, daemon을 띄우는 명령은 Dagu로 넘긴다.
# computing-setup-pm2-update DAG를 설치한 기기에서만 동작하고, 다른 기기에서는 pm2를 그대로 실행한다.
set -l script (status dirname)/main.sh

function pm2 --description 'Run pm2, but start its daemon only through Dagu' --inherit-variable script
    # Dagu step 안에서는 그대로 실행한다. 여기서 띄운 daemon은 Dagu의 권한을 물려받는다.
    if set -q DAG_RUN_ID; or not /bin/bash "$script" managed
        command pm2 $argv
        return $status
    end

    switch "$argv[1]"
        case update resurrect
            # 둘 다 daemon을 새로 띄우므로 computing-setup-pm2-update DAG로 넘긴다.
            if test (count $argv) -gt 1
                echo "Usage: pm2 $argv[1]" >&2
                return 2
            end
            /bin/bash "$script" update
            return $status
        case kill
            # kill 뒤에 실행하는 pm2 명령은 이 셸에서 daemon을 새로 띄운다.
            echo 'pm2 kill is blocked: the next pm2 command would start the daemon in this shell.' >&2
            echo 'Restart the daemon through Dagu with `pm2 update`, or run `command pm2 kill` if you mean it.' >&2
            return 1
    end

    # daemon이 없으면 pm2는 어떤 명령이든 이 셸에서 daemon을 새로 띄운다.
    if not /bin/bash "$script" running
        echo 'The pm2 daemon is not running, and pm2 would start it in this shell.' >&2
        echo 'Start it through Dagu with `pm2 update`, or run `command pm2 ...` if you mean it.' >&2
        return 1
    end
    command pm2 $argv
end
