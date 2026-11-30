"""Fail closed before archive-daily on the portable host scheduler."""
import os
from scripts.ops import database_migration_check as c
try:
    p = c.connection_parameters("HOOKSTRIDE_SOURCE_DATABASE_URL")
    if (p["host"] != os.environ["HOOKSTRIDE_BACKUP_EXPECTED_HOST"]
        or p["dbname"] != "hookstride" or p["user"] != "hookstride_backup"
        or p["sslmode"] != "verify-full"):
        raise ValueError
    with c.database("HOOKSTRIDE_SOURCE_DATABASE_URL") as db:
        if db.info.server_version // 10000 != 18:
            raise ValueError
        c.ensure_source(db)
    print("Production backup source verified.")
except Exception:
    raise SystemExit("Unexpected backup source; no archive created.") from None
