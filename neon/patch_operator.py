"""Adapt the known application sync operator without copying its transaction logic."""
import sys
from pathlib import Path

def patch(code):
    start = code.index("def endpoints():")
    end = code.index("\ndef relation(", start)
    original = code[start:end]
    if "HOOKSTRIDE_SYNC_SOURCE_PROJECT" not in original or "pinned Supabase project" not in original:
        raise ValueError("Unexpected upstream endpoint implementation")
    replacement = '''def endpoints():
    source = checks.connection_parameters(SOURCE)
    target = checks.connection_parameters(TARGET)
    require(source["host"] == os.environ.get("HOOKSTRIDE_SYNC_SOURCE_HOST")
            and source["dbname"] == os.environ.get("HOOKSTRIDE_SYNC_SOURCE_DATABASE")
            and source["dbname"] == "hookstride"
            and source["user"] == "hookstride_backup"
            and source["sslmode"] == "verify-full",
            "Unexpected local primary backup source.")
    require(target["host"].endswith(".neon.tech")
            and "-pooler" not in target["host"]
            and target["host"] == os.environ.get("HOOKSTRIDE_SYNC_TARGET_HOST")
            and target["dbname"] == os.environ.get("HOOKSTRIDE_SYNC_TARGET_DATABASE")
            and target["dbname"] == "hookstride_recovery"
            and target["sslmode"] == "verify-full",
            "Unexpected dedicated Neon recovery endpoint.")
    return target

'''
    code = code[:start] + replacement + code[end:]
    marker = "        tables, specs = compatibility(source, target)"
    if code.count(marker) != 1:
        raise ValueError("Unexpected upstream refresh implementation")
    code = code.replace(marker, '''        require(source.info.server_version // 10000 == 18
                and target.info.server_version // 10000 == 18,
                "PostgreSQL 18 required.")
        require(source.execute("SELECT current_user").fetchone()[0] == "hookstride_backup",
                "Read-only backup role required.")
''' + marker)
    compile(code, "<sync-operator>", "exec")
    return code

if __name__ == "__main__":
    src, dst = map(Path, sys.argv[1:])
    dst.write_text(patch(src.read_text()))
