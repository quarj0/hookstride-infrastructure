import importlib.util
import json
import pathlib
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("continuity_probe", pathlib.Path(__file__).resolve().parents[1] / "deploy/continuity_probe.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class ContinuityTests(unittest.TestCase):
    def exercise(self, results):
        now = [0.0]
        logs = []
        def check(origin, path, token, timeout):
            self.assertEqual(origin, module.ORIGINS[0])
            self.assertEqual(token, "synthetic" if path == "/control/v1/me/" else None)
            return results(path, now[0])
        status = module.run(module.ORIGINS[0], "synthetic", 3, 1, 1,
                            check=check, clock=lambda: now[0],
                            sleep=lambda seconds: now.__setitem__(0, now[0] + seconds),
                            emit=lambda msg, **kwargs: logs.append(msg))
        self.assertNotIn("synthetic", "".join(logs))
        self.assertEqual(len(logs), 7)
        return status

    def test_continuous_success(self):
        self.assertEqual(self.exercise(lambda path, now: (True, "ok")), 0)

    def test_single_authenticated_failure_fails_gate(self):
        self.assertEqual(self.exercise(lambda path, now:
            (False, "http_502") if path == "/control/v1/me/" and now == 1 else (True, "ok")), 1)

    def test_authenticated_profile_uses_nested_user_email(self):
        value = {
            "user": {"email": "staging-probe@example.invalid"},
            "memberships": [],
            "support_staff": False,
        }
        self.assertEqual(self.probe_profile(value), (True, "ok"))

    def test_profile_without_valid_nested_user_is_rejected(self):
        for value in (
            {"email": "wrong-contract@example.invalid"},
            {"user": None},
            {"user": []},
            {"user": {"email": 123}},
            {"user": {"email": "   "}},
            [],
        ):
            with self.subTest(value=value):
                self.assertEqual(self.probe_profile(value), (False, "invalid_profile"))

    def probe_profile(self, value):
        with patch.object(module.urllib.request, "build_opener") as opener:
            response = opener.return_value.open.return_value.__enter__.return_value
            response.status = 200
            response.read.return_value = json.dumps(value).encode("utf-8")
            return module.probe(module.ORIGINS[1], "/control/v1/me/", "synthetic", 1)

    def test_redirect_is_rejected(self):
        handler = module.NoRedirect()
        self.assertIsNone(handler.redirect_request(None, None, 302, "", {}, "https://other.example"))

    def test_requires_a_nested_authenticated_profile(self):
        for payload, expected in (
            ({"user": {"email": "fixture@example.invalid"}, "memberships": []}, (True, "ok")),
            ({"email": "flat@example.invalid"}, (False, "invalid_profile")),
            ({"user": {"email": " "}}, (False, "invalid_profile")),
            ({"user": None}, (False, "invalid_profile")),
        ):
            with self.subTest(payload=payload):
                with patch.object(module.urllib.request, "build_opener") as opener:
                    response = opener.return_value.open.return_value.__enter__.return_value
                    response.status = 200
                    response.read.return_value = json.dumps(payload).encode()
                    self.assertEqual(module.probe(module.ORIGINS[0], "/control/v1/me/", "fixture", 1), expected)

    def test_transport_error_does_not_leak_message(self):
        with patch.object(module.urllib.request, "build_opener") as opener:
            opener.return_value.open.side_effect = OSError("secret")
            self.assertEqual(module.probe(module.ORIGINS[0], "/control/v1/me/", "secret", 1), (False, "OSError"))


if __name__ == "__main__":
    unittest.main()
