#!/usr/bin/env python3
"""Candidate loopback-only API slot controller. Not a Coolify installer."""
import argparse
import contextlib
import fcntl
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import urllib.request
import urllib.error


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class CutoverError(RuntimeError):
    pass


def config(slot, ports):
    public, blue, green = ports
    target = {"blue": blue, "green": green}[slot]
    return f"""# active-slot: {slot}
worker_processes 2;
pid nginx.pid;
error_log error.log warn;
events {{ worker_connections 1024; }}
http {{
    access_log off;
    client_body_temp_path client_body;
    proxy_temp_path proxy_temp;
    fastcgi_temp_path fastcgi_temp;
    uwsgi_temp_path uwsgi_temp;
    scgi_temp_path scgi_temp;
    server {{
        listen 127.0.0.1:{public};
        location / {{
            proxy_pass http://127.0.0.1:{target};
            proxy_http_version 1.1;
            proxy_set_header Connection "";
            proxy_set_header Host $http_host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto https;
            proxy_hide_header X-Hookstride-Candidate-Slot;
            add_header X-Hookstride-Candidate-Slot {slot} always;
            proxy_connect_timeout 3s;
            proxy_read_timeout 35s;
            proxy_next_upstream off;
        }}
    }}
}}
"""


def write_atomic(path, value):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as tmp:
        name = tmp.name
        try:
            tmp.write(value)
            tmp.flush()
            os.fsync(tmp.fileno())
            os.replace(name, path)
            fd = os.open(path.parent, os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        finally:
            if os.path.exists(name):
                os.unlink(name)


def active(text, ports):
    for slot in ("blue", "green"):
        if text == config(slot, ports):
            return slot
    raise CutoverError("Unrecognized candidate configuration; refusing to overwrite")


class Controller:
    def __init__(self, directory, ports, host, token, nginx="nginx"):
        self.directory = Path(directory).resolve()
        self.ports = tuple(ports)
        if len(set(ports)) != 3 or any(not 1024 <= p <= 65535 for p in ports):
            raise CutoverError("Three distinct nonprivileged ports required")
        if not host or any(c.isspace() for c in host) or not token or any(c in token for c in "\r\n"):
            raise CutoverError("Trusted Host and synthetic session token required")
        self.host, self.token, self.nginx = host, token, nginx
        self.path = self.directory / "nginx.conf"
        self.journal = self.directory / "cutover.pending.json"
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect)

    @contextlib.contextmanager
    def locked(self):
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        if self.directory.stat().st_uid != os.getuid() or self.directory.stat().st_mode & 0o077:
            raise CutoverError("Candidate directory must be private and owned by operator")
        with (self.directory / "cutover.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            yield

    def command(self, *args):
        subprocess.run([self.nginx, "-p", str(self.directory) + "/", "-c", str(self.path), *args],
                       check=True, timeout=10, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def probe(self, port, expected=None):
        for path in ("/ready/", "/control/v1/me/"):
            headers = {"Host": self.host, "X-Forwarded-Proto": "https", "Accept": "application/json",
                       "Connection": "close"}
            if path.endswith("/me/"):
                headers["Authorization"] = "Bearer " + self.token
            request = urllib.request.Request(f"http://127.0.0.1:{port}{path}", headers=headers)
            with self.opener.open(request, timeout=2) as response:
                if response.status != 200 or (expected and response.headers.get("X-Hookstride-Candidate-Slot") != expected):
                    raise CutoverError("Unexpected response or active slot")
                if path.endswith("/me/"):
                    data = json.loads(response.read(65537))
                    user = data.get("user") if isinstance(data, dict) else None
                    email = user.get("email") if isinstance(user, dict) else None
                    if not isinstance(email, str) or not email.strip():
                        raise CutoverError("Invalid authenticated profile")

    def wait(self, port, expected=None):
        deadline = time.monotonic() + 12
        consecutive = 0
        while time.monotonic() < deadline:
            try:
                self.probe(port, expected)
                consecutive += 1
                if consecutive == 3:
                    return
            except (OSError, ValueError, CutoverError):
                consecutive = 0
            time.sleep(0.2)
        raise CutoverError("Candidate probe did not stabilize")

    def require_clean(self):
        if self.journal.exists():
            raise CutoverError("Unfinished cutover; run recover before continuing")

    def record(self, old, target):
        self.require_clean()
        write_atomic(self.journal, json.dumps({
            "version": 1, "ports": list(self.ports), "old": old, "target": target
        }, sort_keys=True) + "\n")

    def clear(self):
        self.journal.unlink()
        fd = os.open(self.directory, os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)

    def restore(self, old):
        self.wait(self.ports[1 if old == "blue" else 2])
        write_atomic(self.path, config(old, self.ports))
        self.command("-t")
        self.command("-s", "reload")
        self.wait(self.ports[0], old)

    def recover(self):
        with self.locked():
            if not self.journal.exists():
                self.wait(self.ports[0], active(self.path.read_text(), self.ports))
                return
            state = json.loads(self.journal.read_text())
            if (not isinstance(state, dict)
                    or set(state) != {"version", "ports", "old", "target"}
                    or type(state["version"]) is not int or state["version"] != 1
                    or state["ports"] != list(self.ports)
                    or state["old"] not in ("blue", "green")
                    or state["target"] not in ("blue", "green")
                    or state["old"] == state["target"]):
                raise CutoverError("Invalid cutover journal; manual intervention required")
            active(self.path.read_text(), self.ports)
            self.restore(state["old"])
            self.clear()

    def init(self, slot):
        with self.locked():
            self.require_clean()
            if self.path.exists() or (self.directory / "nginx.pid").exists():
                raise CutoverError("Candidate already initialized")
            self.wait(self.ports[1 if slot == "blue" else 2])
            write_atomic(self.path, config(slot, self.ports))
            self.command("-t")
            self.command()
            self.wait(self.ports[0], slot)

    def switch(self, target, *, emergency=False):
        with self.locked():
            self.require_clean()
            previous = self.path.read_text()
            old = active(previous, self.ports)
            if old == target:
                self.wait(self.ports[0], old)
                return
            # Explicit recovery may bypass an unhealthy current slot, never
            # destination readiness or post-switch authenticated verification.
            if not emergency:
                self.wait(self.ports[0], old)
            self.wait(self.ports[1 if target == "blue" else 2])
            self.record(old, target)
            try:
                write_atomic(self.path, config(target, self.ports))
                self.command("-t")
                self.command("-s", "reload")
                self.wait(self.ports[0], target)
            except Exception:
                try:
                    self.restore(old)
                    self.clear()
                except Exception:
                    raise CutoverError("Rollback failed: operator intervention required") from None
                raise CutoverError("Switch failed; previous slot restored") from None
            self.clear()
            # Never stop either backend; the operator must prove drain separately.

    def stop(self):
        with self.locked():
            self.require_clean()
            active(self.path.read_text(), self.ports)
            self.command("-s", "quit")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("init", "switch", "recover", "stop"))
    parser.add_argument("--directory", required=True)
    parser.add_argument("--ports", type=int, nargs=3, required=True, metavar=("PROXY", "BLUE", "GREEN"))
    parser.add_argument("--host", required=True)
    parser.add_argument("--slot", choices=("blue", "green"), default="blue")
    parser.add_argument("--emergency", action="store_true", help="Allow switch away from an unhealthy active slot")
    args = parser.parse_args()
    if args.emergency and args.action != "switch":
        parser.error("--emergency is only valid with switch")
    try:
        controller = Controller(args.directory, args.ports, args.host, os.environ.get("HOOKSTRIDE_PROBE_TOKEN"))
        if args.action in ("stop", "recover"):
            getattr(controller, args.action)()
        elif args.action == "switch":
            controller.switch(args.slot, emergency=args.emergency)
        else:
            controller.init(args.slot)
    except (CutoverError, OSError, ValueError, subprocess.SubprocessError):
        parser.exit(1, "Candidate operation failed; inspect private state and proxy logs before retrying.\n")


if __name__ == "__main__":
    main()
