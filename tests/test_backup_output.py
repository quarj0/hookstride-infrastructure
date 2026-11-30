"""Exercise the actual container shell command with synthetic operator output."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class BackupOutputTests(unittest.TestCase):
    def test_only_archive_json_is_captured_and_preflight_failure_stops_backup(self):
        script = (ROOT / "backup/run.sh").read_text()
        command = re.search(r"""\bsh -ec '([^']+)'""", script).group(1)
        with tempfile.TemporaryDirectory() as folder:
            stub = Path(folder) / "python"
            stub.write_text("""#!/bin/sh
case "$1" in
  /app/check-source.py)
    printf '%s\\n' 'Production backup source verified.'
    exit "${PREFLIGHT_STATUS:-0}"
    ;;
  scripts/ops/database_sync.py)
    test "$2" = archive-daily || exit 2
    printf '%s\\n' '{"backup":{"uploaded":true,"download_verified":true}}'
    ;;
  *) exit 99;;
esac
""")
            stub.chmod(0o755)
            env = dict(os.environ, PATH=folder + os.pathsep + os.environ["PATH"])
            env["PREFLIGHT_STATUS"] = "0"
            result = subprocess.run(["sh", "-ec", command], env=env, text=True, capture_output=True, check=True)
            self.assertEqual(json.loads(result.stdout), {"backup": {"uploaded": True, "download_verified": True}})
            self.assertIn("Production backup source verified.", result.stderr)
            env["PREFLIGHT_STATUS"] = "7"
            failed = subprocess.run(["sh", "-ec", command], env=env, text=True, capture_output=True)
            self.assertEqual(failed.returncode, 7)
            self.assertEqual(failed.stdout, "")

if __name__ == "__main__":
    unittest.main()
