#!/usr/bin/env python3
"""Read-only availability gate; run from outside the deployment host."""
import argparse
import concurrent.futures
import json
import os
import sys
import time
import urllib.error
import urllib.request

ORIGINS = ("https://api.hookstride.com", "https://api-dev.hookstride.com")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def probe(origin, path, token, timeout):
    headers = {"Accept": "application/json", "Cache-Control": "no-cache"}
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(origin + path, headers=headers, method="GET")
    opener = urllib.request.build_opener(NoRedirect)
    try:
        with opener.open(request, timeout=timeout) as response:
            if response.status != 200:
                return False, "http_" + str(response.status)
            if token:
                data = json.loads(response.read(65537))
                user = data.get("user") if isinstance(data, dict) else None
                email = user.get("email") if isinstance(user, dict) else None
                if not isinstance(email, str) or not email.strip():
                    return False, "invalid_profile"
            return True, "ok"
    except urllib.error.HTTPError as exc:
        return False, "http_" + str(exc.code)
    except Exception as exc:
        # Never emit a response body, URL, headers, token or exception message.
        return False, type(exc).__name__


def run(origin, token, duration, interval, timeout, *, check=probe, clock=time.monotonic, sleep=time.sleep, emit=print):
    endpoints = [("/ready/", None)]
    if token:
        endpoints.append(("/control/v1/me/", token))
    counts = {path: {"ok": 0, "failed": 0} for path, _ in endpoints}
    start = clock()
    next_sample = start
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(endpoints)) as pool:
        while next_sample < start + duration:
            remaining = next_sample - clock()
            if remaining > 0:
                sleep(remaining)
            if clock() >= start + duration:
                break
            jobs = [(path, pool.submit(check, origin, path, secret, timeout)) for path, secret in endpoints]
            for path, future in jobs:
                ok, reason = future.result()
                counts[path]["ok" if ok else "failed"] += 1
                emit(json.dumps({"elapsed_seconds": round(clock() - start, 3), "endpoint": path, "ok": ok, "result": reason}), flush=True)
            next_sample += interval
            # Never burst to catch up missed samples.
            next_sample = max(next_sample, clock())
    emit(json.dumps({"summary": counts, "duration_seconds": round(clock() - start, 3)}), flush=True)
    return 0 if all(v["ok"] > 0 and v["failed"] == 0 for v in counts.values()) else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origin", required=True, choices=ORIGINS)
    parser.add_argument("--duration", type=int, default=300)
    parser.add_argument("--interval", type=float, default=1)
    parser.add_argument("--timeout", type=float, default=3)
    parser.add_argument("--public-only", action="store_true", help="Diagnostic only; not authenticated deployment acceptance")
    args = parser.parse_args()
    if not 10 <= args.duration <= 3600 or not 0.25 <= args.interval <= 10 or not 0.25 <= args.timeout <= 10:
        parser.error("duration must be 10–3600 seconds; interval and timeout must be within supported bounds")
    token = None if args.public_only else os.environ.get("HOOKSTRIDE_PROBE_TOKEN")
    if not args.public_only and not token:
        parser.error("set HOOKSTRIDE_PROBE_TOKEN to a dedicated synthetic session token, or choose --public-only")
    if token and any(c in token for c in "\r\n"):
        parser.error("invalid token")
    return run(args.origin, token, args.duration, args.interval, args.timeout)


if __name__ == "__main__":
    sys.exit(main())
