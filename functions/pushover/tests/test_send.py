"""Exercise the Fish command without sending real Pushover notifications."""

import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[3]
FISH = shutil.which("fish")


@unittest.skipUnless(FISH and shutil.which("jq"), "Fish and jq are required")
class PushoverTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-pushover-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.request = self.root / "request.json"
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith("PUSHOVER_")}
        self.env.update({
            "PATH": str(self.root) + ":" + os.environ["PATH"],
            "PUSHOVER_USER": "fixture-user",
            "PUSHOVER_CHANNEL_FINANCE": "fixture-finance-token",
            "PUSHOVER_CHANNEL_SYSTEM": "fixture-system-token",
            "TEST_REQUEST": str(self.request),
        })
        curl = self.root / "curl"
        curl.write_text('''#!/usr/bin/python3
import json, os, sys
from pathlib import Path
Path(os.environ["TEST_REQUEST"]).write_text(json.dumps(sys.argv[1:]))
print(os.environ.get("TEST_RESPONSE", '{"status":1,"request":"fixture"}'))
sys.exit(int(os.environ.get("TEST_CURL_STATUS", "0")))
''')
        curl.chmod(0o755)
        self.source = "source " + shlex.quote(str(REPO / "functions.fish")) + "; "

    def run_send(self, *args, **env):
        return subprocess.run(
            [FISH, "--no-config", "-c", self.source + "pushover $argv", "--", *args],
            env=dict(self.env, **env), text=True, capture_output=True)

    def parameters(self, endpoint="https://api.pushover.net/1/messages.json"):
        args = json.loads(self.request.read_text())
        self.assertEqual(args[-1], endpoint)
        self.assertIn("--fail-with-body", args)
        self.assertLess(int(args[args.index("--max-time") + 1]), 30)
        return dict(args[i + 1].split("=", 1) for i, arg in enumerate(args)
                    if arg == "--data-urlencode")

    def test_channel_mapping_and_message_are_preserved(self):
        message = '시장 알림: A&B = +100%\n"quotes" \'single\' $HOME $(touch ignored) @file'
        for channel in ("finance", "system", "market_2"):
            with self.subTest(channel=channel):
                result = self.run_send(channel, message,
                                       PUSHOVER_CHANNEL_MARKET_2="fixture-market_2-token")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertEqual(result.stderr, "")
                self.assertEqual(self.parameters(), {
                    "token": "fixture-" + channel + "-token",
                    "user": "fixture-user", "message": message,
                })

    def test_invalid_inputs_do_not_send(self):
        for args in ((), ("system",), ("system", "one", "two"),
                     ("Finance", "text"), ("bad-channel", "text"),
                     ("system\n", "text"), ("system", ""), ("system", "가" * 1025)):
            with self.subTest(args=args[:1]):
                result = self.run_send(*args)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(self.request.exists())

    def test_missing_configuration_names_the_variable_without_sending(self):
        for key in ("PUSHOVER_USER", "PUSHOVER_CHANNEL_SYSTEM"):
            with self.subTest(key=key):
                result = self.run_send("system", "text", **{key: ""})
                self.assertEqual(result.returncode, 2)
                self.assertIn(key, result.stderr)
                self.assertNotIn("fixture-", result.stderr)
                self.assertFalse(self.request.exists())
        result = self.run_send("unknown", "text")
        self.assertEqual(result.returncode, 2)
        self.assertIn("PUSHOVER_CHANNEL_UNKNOWN", result.stderr)

    def test_api_and_transport_failures_are_unsuccessful(self):
        cases = [
            ('{"status":0,"errors":["invalid token"]}', "0", 1, "invalid token"),
            ('{"status":0,"errors":["message rejected"]}', "22", 22, "message rejected"),
            ('{"status":1}', "22", 22, "delivery failed"),
            ("not json", "0", 1, "invalid response"),
            ("", "28", 28, "delivery failed"),
        ]
        for response, status, expected, error in cases:
            with self.subTest(response=response, status=status):
                result = self.run_send("system", "text", TEST_RESPONSE=response,
                                       TEST_CURL_STATUS=status)
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertIn(error, result.stderr)
                self.assertNotIn("fixture-", result.stderr)

    def test_dagu_sh_command_passes_event_values_literally(self):
        error = 'quoted "error"; $(touch ignored)\nsecond line'
        fish_code = self.source + 'pushover system "Dagu: $DAG_NAME [$STATUS]\n$ERROR"'
        command = shlex.quote(FISH) + " --no-config -c " + shlex.quote(fish_code)
        result = subprocess.run(["/bin/sh", "-c", command],
                                env=dict(self.env, DAG_NAME="daily job", STATUS="failed", ERROR=error),
                                text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.parameters()["message"], "Dagu: daily job [failed]\n" + error)

    def test_messages_that_look_like_options_are_sent_literally(self):
        # 옵션은 channel 앞에서만 읽으므로, 변수로 넘긴 message가 '-'로 시작해도 기존처럼 보낸다.
        for message in ("-x 시세", "--priority", "--", "-h"):
            with self.subTest(message=message):
                result = self.run_send("system", message)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.parameters(), {
                    "token": "fixture-system-token", "user": "fixture-user", "message": message,
                })

    def test_options_before_channel_add_only_given_fields(self):
        result = self.run_send("--title", "market 시세 오류", "--url", "https://example.com/1",
                               "--url-title", "Issue #1", "--priority", "0", "finance", "text")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.parameters(), {
            "token": "fixture-finance-token", "user": "fixture-user", "message": "text",
            "priority": "0", "title": "market 시세 오류",
            "url": "https://example.com/1", "url_title": "Issue #1",
        })

    def test_emergency_sends_retry_expire_and_tags(self):
        result = self.run_send("--priority", "2", "--retry", "120", "--expire", "10800",
                               "--tags", "market-health-check-20261218-123413", "finance", "text")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.parameters(), {
            "token": "fixture-finance-token", "user": "fixture-user", "message": "text",
            "priority": "2", "retry": "120", "expire": "10800",
            "tags": "market-health-check-20261218-123413",
        })

    def test_invalid_options_do_not_send(self):
        emergency = ("--priority", "2", "--retry", "120", "--expire", "10800")
        for options in (("--priority", "3"), ("--priority", "2"),
                        ("--priority", "2", "--retry", "29", "--expire", "60"),
                        ("--priority", "2", "--retry", "60", "--expire", "10801"),
                        ("--priority", "2", "--retry", "x", "--expire", "60"),
                        ("--retry", "60"), ("--tags", "a"), ("--priority", "1", "--expire", "60"),
                        emergency + ("--tags", "bad tag"), ("--url-title", "Issue"),
                        ("--title", "가" * 251), ("--url", "u" * 513),
                        ("--url", "u", "--url-title", "가" * 101), ("--unknown", "x"),
                        ("--priority",)):
            with self.subTest(options=options):
                result = self.run_send(*options, "finance", "text")
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(self.request.exists())

    def test_options_after_channel_are_not_options(self):
        result = self.run_send("finance", "--priority", "2")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertFalse(self.request.exists())

    def test_cancel_tag_posts_only_the_token(self):
        tag = "market-health-check-20261218-123413"
        result = self.run_send("--cancel-tag", tag, "finance")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.parameters(f"https://api.pushover.net/1/receipts/cancel_by_tag/{tag}.json"),
                         {"token": "fixture-finance-token"})

    def test_invalid_cancel_does_not_send(self):
        for args in (("--cancel-tag", "t", "finance", "text"), ("--cancel-tag", "t"),
                     ("--cancel-tag", "bad/tag", "finance"), ("--cancel-tag", "", "finance"),
                     ("--cancel-tag", "t", "--priority", "2", "finance"), ("--cancel-tag", "t", "Finance")):
            with self.subTest(args=args):
                result = self.run_send(*args)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(self.request.exists())

    def test_cancel_failure_is_unsuccessful(self):
        result = self.run_send("--cancel-tag", "t", "finance",
                               TEST_RESPONSE='{"status":0,"errors":["receipt not found"]}')
        self.assertEqual(result.returncode, 1)
        self.assertIn("receipt not found", result.stderr)


if __name__ == "__main__":
    unittest.main()
