import importlib.util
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

    def test_redirect_is_rejected(self):
        handler = module.NoRedirect()
        self.assertIsNone(handler.redirect_request(None, None, 302, "", {}, "https://other.example"))

    def test_transport_error_does_not_leak_message(self):
        with patch.object(module.urllib.request, "build_opener") as opener:
            opener.return_value.open.side_effect = OSError("secret")
            self.assertEqual(module.probe(module.ORIGINS[0], "/control/v1/me/", "secret", 1), (False, "OSError"))


if __name__ == "__main__":
    unittest.main()
