"""Run inside the reviewed operator image; allowlisted recovery metadata operations."""
import re
import sys
from pathlib import Path
from scripts.ops import database_archive as archive

def main():
    mode, value = sys.argv[1:]
    env, bucket = archive.storage_environment()
    root = f"backup:{bucket}/manifests"
    if mode == "latest":
        output = archive.run(["rclone", "lsf", "--files-only", root], environment=env)
        names = sorted(n for n in output.decode().splitlines()
                       if re.fullmatch(r"[0-9]{8}T[0-9]{6}Z-[a-f0-9]{32}\.dump\.age\.json", n))
        if not names:
            raise ValueError
        print(names[-1])
        return
    path = Path(value)
    if not re.fullmatch(r"[0-9]{8}T[0-9]{6}Z-[a-f0-9]{32}\.dump\.age\.json", path.name):
        raise ValueError
    remote = f"{root}/{path.name}"
    if mode == "upload":
        archive.run(["rclone", "copyto", "--immutable", str(path), remote], environment=env)
        downloaded = archive.run(["rclone", "cat", remote], environment=env)
        if downloaded != path.read_bytes():
            raise ValueError
    elif mode == "fetch":
        with path.open("xb") as f:
            f.write(archive.run(["rclone", "cat", remote], environment=env))
    else:
        raise ValueError

if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Manifest storage operation failed.") from None
