"""DAG 설치와 queue 요청 테스트. 실제 Dagu 대신 임시 HOME과 가짜 dagu 명령을 쓴다."""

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
SOURCES = sorted((REPO / "dags").glob("*.yaml"))


class DagTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-dags-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.dags = self.home / ".config/dagu/dags"
        self.commands = self.root / "commands"
        self.commands.mkdir()
        self.dagu = self.commands / "dagu"
        self.events = self.root / "events"
        self.dagu.write_text("#!/usr/bin/python3\n" + textwrap.dedent(r'''
            import os, sys
            with open(os.environ["TEST_EVENTS"], "a") as events:
                events.write(" ".join(sys.argv[1:]) + "\n")
        ''').lstrip())
        self.dagu.chmod(0o755)
        self.script = FUNCTION_DIR / "main.sh"
        self.env = dict(os.environ, HOME=str(self.home), COMPUTING_SETUP_DAGU_BIN=str(self.dagu),
                        PATH=str(self.commands) + ":/usr/bin:/bin:/usr/sbin:/sbin",
                        TEST_EVENTS=str(self.events))

    def run_script(self, *args):
        return subprocess.run(["/bin/bash", str(self.script), *args], env=self.env,
                              text=True, capture_output=True)

    def assert_success(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def installed(self):
        return sorted(path.name for path in self.dags.glob("*.yaml"))

    def test_repository_dags_leave_working_dir_and_group_to_the_installer(self):
        self.assertEqual([path.name for path in SOURCES], ["deploy.yaml", "pm2-update.yaml"])
        for source in SOURCES:
            with self.subTest(source=source.name):
                for line in source.read_text().splitlines():
                    self.assertFalse(line.startswith(("working_dir:", "group:")), line)

    def test_install_adds_prefix_working_dir_and_group(self):
        result = self.run_script("install-dags")
        self.assert_success(result)
        self.assertEqual(self.installed(), ["computing-setup-deploy.yaml", "computing-setup-pm2-update.yaml"])
        for source in SOURCES:
            with self.subTest(source=source.name):
                text = (self.dags / ("computing-setup-" + source.name)).read_text()
                self.assertTrue(text.startswith(source.read_text()))
                self.assertTrue(text.endswith("\nworking_dir: '" + str(REPO.resolve()) + "'\n"
                                              "group: computing-setup\n"), text)
        # Dagu가 읽지 않도록 임시 파일은 남기지 않는다.
        self.assertEqual(sorted(path.name for path in self.dags.iterdir()), self.installed())

    def test_install_rewrites_only_changed_dags(self):
        self.assert_success(self.run_script("install-dags"))
        deploy = self.dags / "computing-setup-deploy.yaml"
        pm2_update = self.dags / "computing-setup-pm2-update.yaml"
        before = pm2_update.stat().st_ino
        deploy.write_text("changed\n")

        result = self.run_script("install-dags")
        self.assert_success(result)
        self.assertEqual(result.stdout, "Installed: " + str(deploy) + "\n")
        self.assertEqual(pm2_update.stat().st_ino, before)

        result = self.run_script("install-dags")
        self.assert_success(result)
        self.assertEqual(result.stdout, "DAGs are up to date.\n")

    def test_install_removes_only_stale_dags_of_this_repository(self):
        self.dags.mkdir(parents=True)
        for name in ("computing-setup-old.yaml", "computing-setup.yaml", "me-deploy.yaml"):
            (self.dags / name).write_text("steps: []\n")
        result = self.run_script("install-dags")
        self.assert_success(result)
        self.assertIn("Removed: " + str(self.dags / "computing-setup-old.yaml"), result.stdout)
        self.assertEqual(self.installed(), ["computing-setup-deploy.yaml", "computing-setup-pm2-update.yaml",
                                            "computing-setup.yaml", "me-deploy.yaml"])

    def test_enqueue_asks_the_dagu_service(self):
        self.assert_success(self.run_script("enqueue", "computing-setup-pm2-update"))
        self.assertEqual(self.events.read_text(), "enqueue computing-setup-pm2-update\n")

    def test_enqueue_fails_without_dagu(self):
        self.dagu.unlink()
        result = self.run_script("enqueue", "computing-setup-pm2-update")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Dagu is not installed", result.stderr)

    def test_wrong_arguments_are_usage_errors(self):
        for args in (("install-dags", "extra"), ("enqueue",), ("enqueue", "a", "b")):
            with self.subTest(args=args):
                self.assertEqual(self.run_script(*args).returncode, 2)
        self.assertFalse(self.dags.exists())

    @unittest.skipUnless(shutil.which("fish"), "Fish is required")
    def test_fish_command_installs_dags(self):
        source = "source " + shlex.quote(str(REPO / "functions.fish")) + "; "
        result = subprocess.run([shutil.which("fish"), "--no-config", "-c", source + "install-dagu-dags"],
                                env=self.env, text=True, capture_output=True)
        self.assert_success(result)
        self.assertEqual(self.installed(), ["computing-setup-deploy.yaml", "computing-setup-pm2-update.yaml"])


if __name__ == "__main__":
    unittest.main()
