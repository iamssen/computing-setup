"""pm2 wrapper 테스트. 실제 pm2·Dagu 대신 PATH 앞의 가짜 명령을 쓴다."""

import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import textwrap
import unittest


FUNCTION_DIR = Path(__file__).resolve().parents[1]
REPO = FUNCTION_DIR.parents[1]


@unittest.skipUnless(shutil.which("fish"), "Fish is required")
class Pm2WrapperTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-pm2-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.commands = self.root / "commands"
        self.commands.mkdir()
        self.events = self.root / "events"
        self.env = dict(os.environ, HOME=str(self.home),
                        PATH=str(self.commands) + ":/usr/bin:/bin:/usr/sbin:/sbin",
                        COMPUTING_SETUP_DAGU_BIN=str(self.commands / "dagu"),
                        TEST_EVENTS=str(self.events))
        for name in ("DAG_RUN_ID", "PM2_HOME"):
            self.env.pop(name, None)
        for name in ("pm2", "dagu"):
            self.make_command(name, r'''
                import os, sys
                with open(os.environ["TEST_EVENTS"], "a") as events:
                    events.write(os.path.basename(sys.argv[0]) + ":" + " ".join(sys.argv[1:]) + "\n")
            ''')

    def make_command(self, name, body):
        path = self.commands / name
        path.write_text("#!/usr/bin/python3\n" + textwrap.dedent(body).lstrip())
        path.chmod(0o755)

    def manage(self):
        dags = self.home / ".config/dagu/dags"
        dags.mkdir(parents=True)
        (dags / "computing-setup-pm2-update.yaml").write_text("steps: []\n")

    def start_daemon(self, pid=None):
        pm2_home = self.home / ".pm2"
        pm2_home.mkdir(exist_ok=True)
        # 살아 있는 pid로 이 테스트 프로세스를 쓴다.
        (pm2_home / "pm2.pid").write_text(str(pid or os.getpid()))

    def run_fish(self, command, **env):
        source = "source " + shlex.quote(str(REPO / "functions.fish")) + "; "
        return subprocess.run([shutil.which("fish"), "--no-config", "-c", source + command],
                              env=dict(self.env, **env), text=True, capture_output=True)

    def log(self):
        return self.events.read_text() if self.events.exists() else ""

    def test_passes_through_on_a_device_without_the_dag(self):
        # DAG를 설치하지 않은 기기(맥북)에서는 daemon이 없어도 pm2를 그대로 실행한다.
        for command in ("pm2 update", "pm2 kill", "pm2 ls"):
            with self.subTest(command=command):
                result = self.run_fish(command)
                self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log(), "pm2:update\npm2:kill\npm2:ls\n")

    def test_update_and_resurrect_are_queued_to_dagu(self):
        self.manage()
        for command in ("pm2 update", "pm2 resurrect"):
            with self.subTest(command=command):
                result = self.run_fish(command)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("Queued computing-setup-pm2-update", result.stdout)
        self.assertEqual(self.log(), "dagu:enqueue computing-setup-pm2-update\n" * 2)

    def test_update_rejects_extra_arguments(self):
        self.manage()
        result = self.run_fish("pm2 update --force")
        self.assertEqual(result.returncode, 2)
        self.assertEqual(self.log(), "")

    def test_kill_is_blocked(self):
        self.manage()
        self.start_daemon()
        result = self.run_fish("pm2 kill")
        self.assertEqual(result.returncode, 1)
        self.assertIn("pm2 kill is blocked", result.stderr)
        self.assertEqual(self.log(), "")

    def test_commands_run_while_the_daemon_is_up(self):
        self.manage()
        self.start_daemon()
        result = self.run_fish("pm2 restart me --update-env")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log(), "pm2:restart me --update-env\n")

    def test_commands_are_blocked_while_the_daemon_is_down(self):
        # daemon이 없으면 pm2가 이 셸에서 daemon을 띄우므로 막는다. pid 파일이 없거나 죽은 pid인 경우.
        self.manage()
        dead = subprocess.Popen(["/usr/bin/true"])
        dead.wait()
        for setup in (lambda: None, lambda: self.start_daemon(dead.pid)):
            setup()
            result = self.run_fish("pm2 ls")
            self.assertEqual(result.returncode, 1)
            self.assertIn("The pm2 daemon is not running", result.stderr)
        self.assertEqual(self.log(), "")

    def test_passes_through_inside_a_dagu_step(self):
        # Dagu step 안에서 띄운 daemon은 Dagu의 권한을 물려받으므로 그대로 실행한다.
        self.manage()
        for command in ("pm2 update", "pm2 kill", "pm2 ls"):
            with self.subTest(command=command):
                result = self.run_fish(command, DAG_RUN_ID="run-1")
                self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log(), "pm2:update\npm2:kill\npm2:ls\n")


if __name__ == "__main__":
    unittest.main()
