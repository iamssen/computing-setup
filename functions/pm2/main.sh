#!/bin/bash
# pm2 daemon을 Dagu로만 띄우기 위한 보조 작업. main.fish의 pm2 wrapper가 서브커맨드로 호출한다.
#   main.sh managed    이 기기에 computing-setup-pm2-update DAG가 설치되어 있으면 성공한다
#   main.sh update     computing-setup-pm2-update DAG를 queue에 넣어 Dagu가 pm2 update를 실행하게 한다
#   main.sh running    pm2 daemon이 떠 있으면 성공한다
#
# macOS는 Dropbox 같은 보호 폴더의 접근 권한을 프로세스를 띄운 앱 기준으로 판정한다.
# SSH나 Terminal에서 띄운 daemon은 그 앱의 권한을 물려받으므로, daemon은 Dagu에서만 띄운다.
# install-dagu-dags로 DAG를 설치한 기기(맥미니 서버)만 이렇게 관리하고, 다른 기기의 pm2는 그대로 둔다.
set -euo pipefail
script_dir=$(dirname "${BASH_SOURCE[0]}")
source "$script_dir/../_shared/lib.sh"

# ── 설정 ─────────────────────────────────────────────────────────────

pm2_update_dag=computing-setup-pm2-update
pm2_update_dag_file=$HOME/.config/dagu/dags/$pm2_update_dag.yaml
pid_file=${PM2_HOME:-$HOME/.pm2}/pm2.pid

# ── 서브커맨드 ───────────────────────────────────────────────────────

cmd_managed() {
    (( $# == 0 )) || usage_error 'main.sh managed'
    [[ -f $pm2_update_dag_file ]]
}

cmd_update() {
    (( $# == 0 )) || usage_error 'pm2 update'
    /bin/bash "$script_dir/../dagu/main.sh" enqueue "$pm2_update_dag"
    echo "Queued $pm2_update_dag. Dagu restarts the pm2 daemon. Check the run in the Dagu web UI."
}

cmd_running() {
    (( $# == 0 )) || usage_error 'main.sh running'
    local pid
    [[ -f $pid_file ]] || return 1
    pid=$(<"$pid_file")
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null
}

main() {
    local subcommand=${1:-}
    shift || true
    case $subcommand in
        managed) cmd_managed "$@" ;;
        update) cmd_update "$@" ;;
        running) cmd_running "$@" ;;
        *) usage_error 'main.sh <managed | update | running>' ;;
    esac
}

main "$@"
