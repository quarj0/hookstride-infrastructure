"""Deterministic interruption tests for the isolated API slot controller."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "api_cutover", Path(__file__).resolve().parents[1] / "deploy/api_cutover.py"
)
module = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(module)


class Interrupted(BaseException):
    """Simulate abrupt process death outside ordinary Exception rollback."""


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.ports = (18080, 18081, 18082)
        self.controller = module.Controller(
            self.tmp.name, self.ports, "synthetic.example.invalid", "synthetic"
        )
        module.write_atomic(self.controller.path, module.config("blue", self.ports))
        self.running = "blue"

    def command(self, *args):
        if args == ("-s", "reload"):
            self.running = module.active(self.controller.path.read_text(), self.ports)

    def wait(self, port, expected=None):
        if port == self.ports[0] and expected != self.running:
            raise module.CutoverError("unexpected runtime slot")

    def test_recover_after_config_write_before_reload(self):
        c = self.controller
        def crash(*args):
            raise Interrupted()
        with patch.object(c, "command", side_effect=crash), patch.object(c, "wait", side_effect=self.wait):
            with self.assertRaises(Interrupted):
                c.switch("green")
        self.assertTrue(c.journal.exists())
        self.assertEqual(self.running, "blue")
        self.assertEqual(module.active(c.path.read_text(), self.ports), "green")
        with self.assertRaisesRegex(module.CutoverError, "Unfinished cutover"):
            c.switch("green")
        with patch.object(c, "command", side_effect=self.command), patch.object(c, "wait", side_effect=self.wait):
            c.recover()
            c.recover()
        self.assertFalse(c.journal.exists())
        self.assertEqual(module.active(c.path.read_text(), self.ports), "blue")

    def test_recover_after_reload_before_verification(self):
        c = self.controller
        def crash(port, expected=None):
            if port == self.ports[0] and expected == "green":
                raise Interrupted()
            self.wait(port, expected)
        with patch.object(c, "command", side_effect=self.command), patch.object(c, "wait", side_effect=crash):
            with self.assertRaises(Interrupted):
                c.switch("green")
        self.assertEqual(self.running, "green")
        self.assertTrue(c.journal.exists())
        with patch.object(c, "command", side_effect=self.command), patch.object(c, "wait", side_effect=self.wait):
            c.recover()
        self.assertEqual(self.running, "blue")
        self.assertFalse(c.journal.exists())

    def test_failed_recovery_retains_journal_and_blocks_switch(self):
        c = self.controller
        c.record("blue", "green")
        with patch.object(c, "wait", side_effect=module.CutoverError("unhealthy")):
            with self.assertRaises(module.CutoverError):
                c.recover()
        self.assertTrue(c.journal.exists())
        with self.assertRaisesRegex(module.CutoverError, "Unfinished cutover"):
            c.switch("green")

    def test_foreign_journal_refuses_recovery(self):
        c = self.controller
        module.write_atomic(c.journal, json.dumps({
            "version": 1, "ports": [1, 2, 3], "old": "blue", "target": "green"
        }))
        with patch.object(c, "command") as command:
            with self.assertRaisesRegex(module.CutoverError, "Invalid cutover journal"):
                c.recover()
            command.assert_not_called()
        self.assertTrue(c.journal.exists())

    def test_successful_switch_clears_journal(self):
        c = self.controller
        with patch.object(c, "command", side_effect=self.command), patch.object(c, "wait", side_effect=self.wait):
            c.switch("green")
        self.assertEqual(self.running, "green")
        self.assertFalse(c.journal.exists())


if __name__ == "__main__":
    unittest.main()
