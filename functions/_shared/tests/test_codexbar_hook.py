"""Run the CodexBar hook as CodexBar does, without sending real Pushover notifications."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest


REPO = Path(__file__).resolve().parents[3]
HOOK = REPO / "codexbar-hook.fish"
FISH = Path("/opt/homebrew/bin/fish")

RESET_AT = "2030-01-02T03:04:05Z"


@unittest.skipUnless(FISH.exists() and shutil.which("jq"), "Fish and jq are required")
class CodexBarHookTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-codexbar-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / "state dir"
        self.requests = self.root / "requests.jsonl"
        curl = self.root / "curl"
        curl.write_text('''#!/usr/bin/python3
import json, os, sys
with open(os.environ["TEST_REQUESTS"], "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
print('{"status":1}')
sys.exit(int(os.environ.get("TEST_CURL_STATUS", "0")))
''')
        curl.chmod(0o755)
        # CodexBar처럼 최소한의 환경만 넘긴다. HOME을 바꿔서 사용자의 fish 설정을 읽지 않게 한다.
        self.env = {
            "HOME": str(self.root),
            "XDG_CONFIG_HOME": str(self.root / "config"),
            "XDG_DATA_HOME": str(self.root / "data"),
            "PATH": str(self.root) + ":/usr/bin:/bin",
            "TZ": "UTC",
            "PUSHOVER_USER": "fixture-user",
            "PUSHOVER_CHANNEL_SYSTEM": "fixture-system-token",
            "COMPUTING_SETUP_CODEXBAR_STATE_DIR": str(self.state),
            "TEST_REQUESTS": str(self.requests),
        }

    def hook(self, event, **values):
        env = dict(self.env, CODEXBAR_EVENT=event, CODEXBAR_PROVIDER="claude")
        for key, value in values.items():
            env[key if key.startswith("TEST_") else "CODEXBAR_" + key.upper()] = value
        return subprocess.run([str(HOOK)], env=env, text=True, capture_output=True,
                              stdin=subprocess.DEVNULL)

    def ok(self, event, **values):
        result = self.hook(event, **values)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout + result.stderr, "")

    def sent(self):
        """지금까지 보낸 메시지를 돌려주고 기록을 비운다."""
        if not self.requests.exists():
            return []
        messages = []
        for line in self.requests.read_text().splitlines():
            args = json.loads(line)
            messages += [arg.split("=", 1)[1] for arg in args if arg.startswith("message=")]
        self.requests.unlink()
        return messages

    def marker(self, window="session"):
        return self.state / ("low-claude-" + window)

    def test_quota_low_only_leaves_a_mark(self):
        self.ok("quota_low", window="session", usage_percent="0.8", reset_at=RESET_AT)
        self.assertEqual(self.sent(), [])
        self.assertEqual(self.marker().read_text(), "0.8\n1893553445\n")

    def test_mark_leaves_unknown_values_empty(self):
        self.ok("quota_low", window="session")
        self.assertEqual(self.marker().read_text(), "\n\n")
        self.ok("quota_low", window="weekly", usage_percent="0.8", reset_at="not a time")
        self.assertEqual(self.marker("weekly").read_text(), "0.8\n\n")

    def test_window_name_is_safe_in_a_file_name(self):
        self.ok("quota_low", window="Opus 4/5")
        self.assertTrue(self.marker("Opus_4_5").is_file())
        self.ok("quota_low")
        self.assertTrue(self.marker("default").is_file())

    def test_quota_reached_marks_and_sends(self):
        self.ok("quota_reached", window="session", usage_percent="1", reset_at=RESET_AT)
        self.assertEqual(self.sent(), ["Claude session quota reached (resets 01-02 03:04)"])
        self.assertTrue(self.marker().is_file())

    def test_unreadable_reset_time_is_shown_as_is(self):
        self.ok("quota_reached", reset_at="soon")
        self.assertEqual(self.sent(), ["Claude quota reached (resets soon)"])

    def test_other_events_are_sent(self):
        cases = [
            ("provider_unavailable", {"status": "major"}, "Claude outage: major"),
            ("provider_unavailable", {}, "Claude outage: unknown"),
            ("provider_recovered", {}, "Claude recovered"),
            ("refresh_failed", {}, "Claude refresh failed: error"),
            ("something_new", {"reset_at": RESET_AT}, "Claude event: something_new"),
        ]
        for event, values, message in cases:
            with self.subTest(event=event, values=values):
                self.ok(event, **values)
                self.assertEqual(self.sent(), [message])

    def test_values_are_passed_literally(self):
        status = 'quoted "error"; $(touch ignored) $HOME *'
        self.ok("refresh_failed", status=status)
        self.assertEqual(self.sent(), ["Claude refresh failed: " + status])

    def test_quota_reset_is_sent_once_and_only_after_a_mark(self):
        self.ok("quota_reset", window="session")
        self.assertEqual(self.sent(), [])
        self.ok("quota_low", window="session", usage_percent="0.8")
        self.ok("quota_reset", window="session", reset_at=RESET_AT)
        self.assertEqual(self.sent(), ["Claude session quota reset"])
        self.assertFalse(self.marker().exists())
        self.ok("quota_reset", window="session")
        self.assertEqual(self.sent(), [])

    def test_stale_mark_is_removed_without_sending(self):
        # (window, windowMinutes, 표시한 뒤 지난 초, 알림 여부)
        cases = [
            ("session", None, 300 * 60 + 3500, True),
            ("session", None, 300 * 60 + 3700, False),
            ("Weekly", None, 10080 * 60 + 3500, True),
            ("Weekly", None, 10080 * 60 + 3700, False),
            ("session", "60", 60 * 60 + 3700, False),
            ("monthly", None, 10 ** 7, True),
            ("session", "unknown", 10 ** 7, True),
        ]
        for window, minutes, age, expected in cases:
            with self.subTest(window=window, minutes=minutes, age=age):
                self.ok("quota_low", window=window)
                marked = time.time() - age
                os.utime(self.marker(window), (marked, marked))
                values = {"window": window}
                if minutes:
                    values["window_minutes"] = minutes
                self.ok("quota_reset", **values)
                self.assertEqual(len(self.sent()), 1 if expected else 0)
                self.assertFalse(self.marker(window).exists())

    def test_usage_updated_uses_the_reset_time_when_both_have_one(self):
        self.ok("quota_low", window="session", usage_percent="0.8", reset_at=RESET_AT)
        # 리셋 시각이 허용 오차 안이면 사용량이 낮아져도 리셋이 아니다.
        self.ok("usage_updated", usage_percent="0", reset_at="2030-01-02T03:34:05Z")
        self.assertEqual(self.sent(), [])
        self.assertTrue(self.marker().is_file())
        self.ok("usage_updated", usage_percent="0.9", reset_at="2030-01-02T03:34:06.123Z")
        self.assertEqual(self.sent(), ["Claude session quota reset"])
        self.assertFalse(self.marker().exists())

    def test_usage_updated_falls_back_to_the_usage_drop(self):
        self.ok("quota_low", window="session", usage_percent="0.8")
        for current in ("0.8", "0.75", "", ".", "-1", "1.2.3", "abc"):
            with self.subTest(current=current):
                self.ok("usage_updated", usage_percent=current)
                self.assertEqual(self.sent(), [])
                self.assertTrue(self.marker().is_file())
        self.ok("usage_updated", usage_percent="0.1")
        self.assertEqual(self.sent(), ["Claude session quota reset"])

    def test_usage_updated_waits_when_the_mark_has_no_usage(self):
        self.ok("quota_low", window="session")
        self.ok("usage_updated", usage_percent="0", reset_at=RESET_AT)
        self.assertEqual(self.sent(), [])
        self.assertTrue(self.marker().is_file())

    def test_usage_updated_checks_both_windows(self):
        self.ok("usage_updated", usage_percent="0")
        self.assertEqual(self.sent(), [])
        self.ok("quota_low", window="session", usage_percent="0.8")
        self.ok("quota_low", window="weekly", usage_percent="0.9")
        self.ok("usage_updated", usage_percent="0", secondary_usage_percent="0")
        self.assertEqual(self.sent(), ["Claude session quota reset", "Claude weekly quota reset"])

    def test_delivery_failure_is_reported(self):
        result = self.hook("provider_recovered", TEST_CURL_STATUS="22")
        self.assertEqual(result.returncode, 22, result.stderr)
        self.assertIn("delivery failed", result.stderr)


if __name__ == "__main__":
    unittest.main()
