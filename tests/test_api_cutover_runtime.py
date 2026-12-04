"""Real Nginx reload stress on isolated loopback synthetic backends only."""
import concurrent.futures
import http.server
import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("api_cutover", Path(__file__).resolve().parents[1] / "deploy/api_cutover.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
TOKEN = "local-synthetic-token"


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 256
    daemon_threads = True


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        code = 200
        if self.path == "/hold/":
            self.server.entered.set()
            if not self.server.release.wait(20):
                code = 503
        elif self.path == "/control/v1/me/":
            if self.headers.get("Authorization") != "Bearer " + TOKEN:
                code = 401
        elif self.path == "/ready/":
            if self.server.unhealthy.is_set():
                code = 503
        else:
            code = 404
        payload = json.dumps({
            "user": {"email": "synthetic@example.invalid"},
            "memberships": [],
            "slot": self.server.slot,
        }).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


class Tests(unittest.TestCase):
    def test_controller_probes_the_real_profile_shape(self):
        server = Server(("127.0.0.1", 0), Handler)
        server.slot = "blue"
        server.unhealthy = threading.Event()
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with tempfile.TemporaryDirectory() as directory:
                ports = (server.server_port, 18081, 18082)
                if len(set(ports)) < 3:
                    ports = (server.server_port, 38081, 38082)
                controller = module.Controller(directory, ports, "synthetic.example.invalid", TOKEN)
                controller.probe(server.server_port)
                with patch.object(controller, "token", "invalid-synthetic-token"):
                    with self.assertRaises(urllib.error.HTTPError) as denied:
                        controller.probe(server.server_port)
                    self.assertEqual(denied.exception.code, 401)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=3)

    def test_reload_and_rollback_under_concurrency(self):
        servers = []
        with tempfile.TemporaryDirectory(prefix="hookstride-cutover-") as directory:
            with socket.socket() as s:
                s.bind(("127.0.0.1", 0))
                public = s.getsockname()[1]
                for slot in ("blue", "green"):
                    server = Server(("127.0.0.1", 0), Handler)
                    server.slot = slot
                    server.entered = threading.Event()
                    server.release = threading.Event()
                    server.unhealthy = threading.Event()
                    servers.append(server)
                    threading.Thread(target=server.serve_forever, daemon=True).start()
            ports = (public, *(server.server_port for server in servers))
            controller = module.Controller(directory, ports, "synthetic.example.invalid", TOKEN)
            stop = threading.Event()
            start = threading.Barrier(17)

            def request(path):
                req = urllib.request.Request(f"http://127.0.0.1:{public}{path}", headers={"Authorization": "Bearer " + TOKEN})
                with urllib.request.urlopen(req, timeout=10) as response:
                    body = json.load(response)
                    self.assertEqual(response.status, 200)
                    self.assertEqual(body["slot"], response.headers["X-Hookstride-Candidate-Slot"])
                    return body["slot"]

            def reader():
                start.wait(timeout=20)
                count = 0
                while not stop.is_set() or count < 500:
                    request("/control/v1/me/")
                    count += 1
                    if count >= 10000:
                        raise AssertionError("cutover did not finish within bounded load")
                return count

            try:
                controller.init("blue")
                with concurrent.futures.ThreadPoolExecutor(max_workers=17) as pool:
                    hold = pool.submit(request, "/hold/")
                    self.assertTrue(servers[0].entered.wait(5))
                    readers = [pool.submit(reader) for _ in range(16)]
                    start.wait(timeout=20)
                    try:
                        for n in range(12):
                            controller.switch("green" if n % 2 == 0 else "blue")
                            if n == 0:
                                servers[0].release.set()
                                self.assertEqual(hold.result(timeout=10), "blue")
                        # Fail only post-switch validation and prove rollback under load.
                        real_wait = controller.wait
                        failed = False

                        def fail_candidate(port, expected=None):
                            nonlocal failed
                            if port == public and expected == "green" and not failed:
                                real_wait(port, expected)
                                self.assertEqual(request("/control/v1/me/"), "green")
                                failed = True
                                raise module.CutoverError("synthetic post-switch failure")
                            return real_wait(port, expected)

                        with patch.object(controller, "wait", side_effect=fail_candidate):
                            with self.assertRaisesRegex(module.CutoverError, "previous slot restored"):
                                controller.switch("green")
                        self.assertTrue(failed)
                        self.assertEqual(request("/control/v1/me/"), "blue")
                        self.assertEqual(module.active(controller.path.read_text(), ports), "blue")
                    finally:
                        stop.set()
                        servers[0].release.set()
                    total = sum(f.result(timeout=90) for f in readers)
                    self.assertGreaterEqual(total, 8000)
                    print(f"Verified {total} successful concurrent profile reads across 12 cutovers and rollback")
                # Recovery from a genuinely unhealthy active upstream must not
                # require that upstream to pass readiness again.
                controller.switch("green")
                servers[1].unhealthy.set()
                with self.assertRaises(urllib.error.HTTPError) as error:
                    request("/ready/")
                self.assertEqual(error.exception.code, 503)
                controller.switch("blue", emergency=True)
                self.assertEqual(request("/ready/"), "blue")
                self.assertEqual(request("/control/v1/me/"), "blue")
                # Emergency mode still refuses an unhealthy destination.
                with self.assertRaises(module.CutoverError):
                    controller.switch("green", emergency=True)
                self.assertEqual(request("/ready/"), "blue")
                servers[1].unhealthy.clear()
            finally:
                if (Path(directory) / "nginx.pid").exists():
                    controller.stop()
                    deadline = time.monotonic() + 10
                    while (Path(directory) / "nginx.pid").exists() and time.monotonic() < deadline:
                        time.sleep(0.1)
                for server in servers:
                    server.shutdown()
                    server.server_close()


    def test_real_process_kill_before_and_after_reload(self):
        # Real SIGKILL against a child controller, never the Nginx master.
        # The child blocks at a known phase; no timing-based crash guesses.
        child_code = r"""
import importlib.util
import pathlib
import signal
import sys
spec = importlib.util.spec_from_file_location("cutover", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
directory = pathlib.Path(sys.argv[2])
ports = tuple(map(int, sys.argv[3:6]))
phase = sys.argv[6]
controller = module.Controller(directory, ports, "synthetic.example.invalid", "local-synthetic-token")
real_command = controller.command
real_wait = controller.wait

def interrupted():
    (directory / "child-at-crash-point").touch()
    while True:
        signal.pause()

def command(*args):
    if phase == "before-reload" and args == ("-t",):
        interrupted()
    return real_command(*args)

def wait(port, expected=None):
    result = real_wait(port, expected)
    if phase == "after-reload" and port == ports[0] and expected == "green":
        interrupted()
    return result

controller.command = command
controller.wait = wait
controller.switch("green")
"""
        with tempfile.TemporaryDirectory(prefix="hookstride-kill-") as directory:
            root = Path(directory)
            servers = []
            child = None
            controller = None
            try:
                with socket.socket() as reservation:
                    reservation.bind(("127.0.0.1", 0))
                    public = reservation.getsockname()[1]
                    for slot in ("blue", "green"):
                        server = Server(("127.0.0.1", 0), Handler)
                        server.slot = slot
                        server.entered = threading.Event()
                        server.release = threading.Event()
                        server.unhealthy = threading.Event()
                        servers.append(server)
                        threading.Thread(target=server.serve_forever, daemon=True).start()
                ports = (public, *(server.server_port for server in servers))
                controller = module.Controller(directory, ports, "synthetic.example.invalid", TOKEN)
                controller.init("blue")
                marker = root / "child-at-crash-point"
                for phase in ("before-reload", "after-reload"):
                    with self.subTest(phase=phase):
                        marker.unlink(missing_ok=True)
                        child = subprocess.Popen(
                            [sys.executable, "-c", child_code, str(Path(module.__file__).resolve()),
                             directory, *map(str, ports), phase],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                        )
                        deadline = time.monotonic() + 30
                        while not marker.exists() and child.poll() is None and time.monotonic() < deadline:
                            time.sleep(0.05)
                        self.assertTrue(marker.exists(), "Child did not reach the deterministic crash point")
                        self.assertIsNone(child.poll())
                        child.kill()
                        self.assertEqual(child.wait(timeout=10), -9)
                        child = None
                        self.assertTrue(controller.journal.is_file())
                        self.assertEqual(module.active(controller.path.read_text(), ports), "green")
                        expected = "blue" if phase == "before-reload" else "green"
                        controller.wait(public, expected)
                        with self.assertRaisesRegex(module.CutoverError, "Unfinished cutover"):
                            controller.switch("green")
                        with self.assertRaisesRegex(module.CutoverError, "Unfinished cutover"):
                            controller.stop()
                        # A new controller instance must recover without any child state.
                        recovered = module.Controller(directory, ports, "synthetic.example.invalid", TOKEN)
                        recovered.recover()
                        recovered.wait(public, "blue")
                        self.assertFalse(recovered.journal.exists())
                        self.assertEqual(module.active(recovered.path.read_text(), ports), "blue")
                        recovered.recover()
                        print(f"Verified actual SIGKILL {phase}, durable fencing and rollback")
                controller.switch("green")
                controller.wait(public, "green")
            finally:
                if child is not None:
                    if child.poll() is None:
                        child.kill()
                    child.wait(timeout=10)
                if controller is not None and (root / "nginx.pid").exists():
                    # Test-only cleanup: quit this private proxy even on an assertion failure.
                    try:
                        controller.command("-s", "quit")
                    finally:
                        deadline = time.monotonic() + 10
                        while (root / "nginx.pid").exists() and time.monotonic() < deadline:
                            time.sleep(0.1)
                for server in servers:
                    server.release.set()
                    server.shutdown()
                    server.server_close()


if __name__ == "__main__":
    unittest.main()
