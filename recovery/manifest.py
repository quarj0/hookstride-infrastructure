"""Signed archive manifest. Ed25519 keys stay outside Git and outside containers."""
import argparse
import base64
import hashlib
import json
import re
import subprocess
import tempfile
from datetime import datetime, timezone, timedelta
from pathlib import Path

ARCHIVE = re.compile(r"[0-9]{8}T[0-9]{6}Z-[a-f0-9]{32}\.dump\.age")
SHA = re.compile(r"[a-f0-9]{64}")

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()

def validate(value, max_age_hours=None):
    if set(value) != {"version", "archive", "sha256", "bytes", "completed_at", "application_revision"}:
        raise ValueError("Unexpected manifest fields")
    if value["version"] != 1 or not ARCHIVE.fullmatch(value["archive"]) or not SHA.fullmatch(value["sha256"]):
        raise ValueError("Invalid archive identity")
    if type(value["bytes"]) is not int or value["bytes"] <= 0:
        raise ValueError("Invalid archive size")
    if not re.fullmatch(r"[a-f0-9]{40}", value["application_revision"]):
        raise ValueError("Invalid revision")
    completed = datetime.fromisoformat(value["completed_at"])
    age = datetime.now(timezone.utc) - completed
    if age < -timedelta(minutes=5) or (max_age_hours is not None and age > timedelta(hours=max_age_hours)):
        raise ValueError("Manifest time outside acceptable window")
    return value

def crypto(mode, key, data, signature=None):
    with tempfile.TemporaryDirectory() as folder:
        body = Path(folder) / "body"
        sig = Path(folder) / "signature"
        body.write_bytes(data)
        args = ["openssl", "pkeyutl", "-rawin", "-inkey", str(key), "-in", str(body)]
        if mode == "sign":
            args += ["-sign", "-out", str(sig)]
        else:
            sig.write_bytes(signature)
            args += ["-verify", "-pubin", "-sigfile", str(sig)]
        subprocess.run(args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return sig.read_bytes() if mode == "sign" else None

def create(result, revision, key):
    if result.get("uploaded") is not True or result.get("download_verified") is not True:
        raise ValueError("Archive was not remotely verified")
    value = validate({"version": 1, "application_revision": revision,
                      **{k: result[k] for k in ("archive", "sha256", "bytes", "completed_at")}})
    return {"manifest": value, "signature": base64.b64encode(crypto("sign", key, canonical(value))).decode()}

def verify(envelope, key, max_age_hours=None):
    if set(envelope) != {"manifest", "signature"}:
        raise ValueError("Invalid envelope")
    value = validate(envelope["manifest"], max_age_hours)
    signature = base64.b64decode(envelope["signature"], validate=True)
    if len(signature) != 64:
        raise ValueError("Expected Ed25519 signature")
    crypto("verify", key, canonical(value), signature)
    return value

def check_archive(value, path):
    if path.name != value["archive"] or path.stat().st_size != value["bytes"]:
        raise ValueError("Archive size/name mismatch")
    with path.open("rb") as source:
        if source.read(len(b"age-encryption.org/v1\n")) != b"age-encryption.org/v1\n":
            raise ValueError("Not an age archive")
        source.seek(0)
        if hashlib.file_digest(source, "sha256").hexdigest() != value["sha256"]:
            raise ValueError("Archive checksum mismatch")

def main():
    p = argparse.ArgumentParser()
    s = p.add_subparsers(dest="mode", required=True)
    a = s.add_parser("sign")
    a.add_argument("result", type=Path)
    a.add_argument("revision")
    a.add_argument("key", type=Path)
    a.add_argument("output", type=Path)
    a = s.add_parser("verify")
    a.add_argument("envelope", type=Path)
    a.add_argument("key", type=Path)
    a.add_argument("--max-age-hours", type=int)
    a.add_argument("--archive", type=Path)
    a = p.parse_args()
    if a.mode == "sign":
        raw = json.loads(a.result.read_text())
        envelope = create(raw.get("backup", raw), a.revision, a.key)
        with a.output.open("x") as f:
            json.dump(envelope, f, sort_keys=True)
    else:
        v = verify(json.loads(a.envelope.read_text()), a.key, a.max_age_hours)
        if a.archive:
            check_archive(v, a.archive)
        print(json.dumps(v, sort_keys=True))

if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Manifest verification/signing failed.") from None
