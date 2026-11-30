"""Read-only recovery checks, executed inside the reviewed operator image."""
import json
from psycopg import sql
from scripts.ops import database_migration_check as c

def main():
    with c.database("HOOKSTRIDE_TARGET_DATABASE_URL") as db:
        if db.info.server_version // 10000 != 18:
            raise c.CheckFailed("Expected PostgreSQL 18.")
        objects = c.ensure_source(db)
        tables = [name for name, kind in objects if kind == "r"]
        rows = sum(db.execute(sql.SQL("SELECT count(*) FROM public.{}").format(
            sql.Identifier(t))).fetchone()[0] for t in tables)
        c.integrity_definitions(db)
        invalid = db.execute("""SELECT count(*) FROM pg_constraint
          WHERE connamespace='public'::regnamespace AND NOT convalidated""").fetchone()[0]
        indexes = db.execute("""SELECT count(*) FROM pg_index i JOIN pg_class c
          ON c.oid=i.indexrelid WHERE c.relnamespace='public'::regnamespace
          AND (NOT i.indisvalid OR NOT i.indisready)""").fetchone()[0]
        keys = c.signing_keys(db)
        destinations = db.execute("SELECT count(*) FROM public.webhooks_endpoint").fetchone()[0]
        if not rows or invalid or indexes or len(keys) != destinations:
            raise c.CheckFailed("Recovery integrity verification failed.")
        print(json.dumps({"tables": len(tables), "rows": rows,
            "sequences": sum(k == "S" for _, k in objects), "signing_secrets": len(keys),
            "invalid_constraints": invalid, "invalid_indexes": indexes,
            "structural_checks_passed": True}))
if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Recovery verification failed; inspect privately.") from None
