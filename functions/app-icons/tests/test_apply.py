"""apply-app-icons tests.

main.sh의 흐름은 가짜 swift로 검증한다. 실제 icon.swift는 파일만 쓰는 render와 실패 경로만 실행한다.
"""

import json
import os
from pathlib import Path
import shlex
import shutil
import struct
import subprocess
import tempfile
import unittest


FUNCTION_DIR = Path(__file__).resolve().parents[1]
REPO = FUNCTION_DIR.parents[1]
HELPER = FUNCTION_DIR / "icon.swift"
SWIFT = shutil.which("swift")

# 호출을 기록하고, behavior.json에 적은 대로 결과를 낸다.
# render는 PNG 자리에 빈 파일을 만들고, apply는 앱 경로별로 정한 결과를 출력하거나 실패한다.
FAKE_SWIFT = '''#!/usr/bin/python3
import json, os, sys
root = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(root, "calls.log"), "a") as log:
    log.write(json.dumps(sys.argv[2:]) + "\\n")
behavior = json.load(open(os.path.join(root, "behavior.json")))
command, first, second = sys.argv[2:5]
if command == "render":
    if first in behavior.get("render_fail", []):
        print("render broke", file=sys.stderr)
        sys.exit(1)
    open(second, "w").close()
elif command == "apply":
    result = behavior["apply"].get(first, "matched")
    if result.startswith("fail:"):
        print(result[5:], file=sys.stderr)
        sys.exit(1)
    print(result)
'''


class ApplyAppIconsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-app-icons-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        swift = self.bin / "swift"
        swift.write_text(FAKE_SWIFT)
        swift.chmod(0o755)
        self.home = self.root / "home"
        self.home.mkdir()
        self.icons = self.root / "icons"
        self.icons.mkdir()
        for name in ("one.com", "two.com"):
            (self.icons / f"{name}.svg").write_text("<svg/>")
        self.set_behavior({})
        self.env = dict(os.environ, HOME=str(self.home), COMPUTING_SETUP_APP_ICONS_DIR=str(self.icons),
                        PATH=f"{self.bin}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")

    def set_behavior(self, behavior):
        (self.bin / "behavior.json").write_text(json.dumps({"apply": {}, **behavior}))

    def write_config(self, config):
        text = config if isinstance(config, str) else json.dumps(config)
        (self.icons / "apps.json").write_text(text)

    def calls(self):
        log = self.bin / "calls.log"
        return [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []

    def run_script(self, *args):
        return subprocess.run(["/bin/bash", str(FUNCTION_DIR / "main.sh"), *args],
                              env=self.env, text=True, capture_output=True)

    def test_renders_and_applies_each_app(self):
        self.write_config({"~/Applications/One.app": "one.com", "/Applications/Two.app": "two.com"})
        self.set_behavior({"apply": {"/Applications/Two.app": "applied"}})
        result = self.run_script("apply")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "One - up to date: one.com\nTwo - applied: two.com\n")
        one_app = f"{self.home}/Applications/One.app"
        self.assertEqual(self.calls(), [
            ["render", f"{self.icons}/one.com.svg", f"{self.icons}/one.com.png"],
            ["apply", one_app, f"{self.icons}/one.com.png"],
            ["render", f"{self.icons}/two.com.svg", f"{self.icons}/two.com.png"],
            ["apply", "/Applications/Two.app", f"{self.icons}/two.com.png"],
        ])

    def test_a_failed_app_does_not_stop_the_others(self):
        self.write_config({"/Applications/One.app": "one.com", "/Applications/Two.app": "two.com"})
        self.set_behavior({"apply": {"/Applications/One.app": "fail:The app refused to quit; skipped."}})
        result = self.run_script("apply")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr, "One - failed: The app refused to quit; skipped.\n")
        self.assertEqual(result.stdout, "Two - up to date: two.com\n")

    def test_a_render_failure_skips_applying(self):
        self.write_config({"/Applications/One.app": "one.com"})
        self.set_behavior({"render_fail": [f"{self.icons}/one.com.svg"]})
        result = self.run_script("apply")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr, "One - failed: render broke\n")
        self.assertEqual([call[0] for call in self.calls()], ["render"])

    def test_bad_entries_fail_without_running_the_helper(self):
        cases = {
            "Relative.app": ("one.com", "must be absolute or start with ~/"),
            "/Applications/Missing.app": ("missing.com", "No icon source"),
            "/Applications/Escape.app": ("../one.com", "Invalid icon name"),
            "/Applications/Hidden.app": (".one", "Invalid icon name"),
        }
        for app, (icon, message) in cases.items():
            with self.subTest(app=app):
                self.write_config({app: icon})
                result = self.run_script("apply")
                self.assertEqual(result.returncode, 1)
                self.assertIn(message, result.stderr)
                self.assertEqual(self.calls(), [])

    def test_invalid_config_is_rejected(self):
        for config in ("[]", '{"/Applications/One.app": 1}', '{"/Applications/One.app": ""}', "not json"):
            with self.subTest(config=config):
                self.write_config(config)
                result = self.run_script("apply")
                self.assertEqual(result.returncode, 1)
                self.assertIn("must map app paths to icon names", result.stderr)
        (self.icons / "apps.json").unlink()
        result = self.run_script("apply")
        self.assertEqual(result.returncode, 1)
        self.assertIn("does not exist", result.stderr)

    def test_empty_config_has_nothing_to_do(self):
        self.write_config({})
        result = self.run_script("apply")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("No apps are listed", result.stdout)

    def test_arguments_are_a_usage_error(self):
        for args in (("apply", "extra"), ("other",), ()):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertEqual(result.returncode, 2)

    @unittest.skipUnless(shutil.which("fish"), "Fish is required")
    def test_fish_command_returns_the_script_status(self):
        source = "source " + shlex.quote(str(REPO / "functions.fish")) + "; "
        self.write_config({"/Applications/One.app": "one.com"})
        for behavior, expected in (({}, 0), ({"apply": {"/Applications/One.app": "fail:no"}}, 1)):
            with self.subTest(expected=expected):
                self.set_behavior(behavior)
                result = subprocess.run([shutil.which("fish"), "--no-config", "-c", source + "apply-app-icons"],
                                        env=dict(self.env, NO_COLOR="1"), text=True, capture_output=True)
                self.assertEqual(result.returncode, expected, result.stderr)
        self.assertEqual(result.stderr, "One - failed: no\n")


def png_size(path):
    data = Path(path).read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    return struct.unpack(">II", data[16:24])


@unittest.skipUnless(SWIFT, "Swift is required")
class IconHelperTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-icon-helper-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def helper(self, *args):
        return subprocess.run([SWIFT, str(HELPER), *args], text=True, capture_output=True)

    def test_repository_icons_render_at_full_size(self):
        # 저장소의 모든 아이콘 원본이 여백 규칙(1024×1024 캔버스)을 지키는지 함께 확인한다.
        svgs = sorted((REPO / "app-icons").glob("*.svg"))
        self.assertTrue(svgs)
        for svg in svgs:
            with self.subTest(svg=svg.name):
                png = self.root / (svg.stem + ".png")
                result = self.helper("render", str(svg), str(png))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(png_size(png), (1024, 1024))

    def test_svg_of_another_size_is_rejected(self):
        svg = self.root / "small.svg"
        svg.write_text('<svg xmlns="http://www.w3.org/2000/svg" width="824" height="824" viewBox="0 0 824 824">'
                       '<rect width="824" height="824"/></svg>')
        result = self.helper("render", str(svg), str(self.root / "small.png"))
        self.assertEqual(result.returncode, 1)
        self.assertIn("must be 1024×1024", result.stderr)
        self.assertFalse((self.root / "small.png").exists())

    def test_apply_rejects_a_path_that_is_not_an_app(self):
        result = self.helper("apply", str(self.root), str(self.root / "missing.png"))
        self.assertEqual(result.returncode, 1)
        self.assertIn("The app was not found", result.stderr)

    def test_unknown_subcommand_is_a_usage_error(self):
        self.assertEqual(self.helper("other").returncode, 2)


if __name__ == "__main__":
    unittest.main()
