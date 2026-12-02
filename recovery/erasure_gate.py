"""Validate recovery-only settings and run the application erasure command offline."""
import os
import re
import sys
from pathlib import Path
from urllib.parse import parse_qsl, urlsplit
from uuid import UUID

REQUIRED = {
    "DATABASE_URL",
    "DJANGO_SECRET_KEY",
    "DJANGO_ALLOWED_HOSTS",
    "HOOKSTRIDE_FRONTEND_ORIGIN",
    "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_DSN",
    "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_KEY",
    "HOOKSTRIDE_ACCOUNT_ERASURE_GO_DATABASE_URL",
    "HOOKSTRIDE_ACCOUNT_ERASURE_FINANCIAL_RETENTION_DAYS",
    "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID",
}
OPTIONAL = {"WEBHOOK_SIGNING_KEYS", "WEBHOOK_SIGNING_ACTIVE_KEY_ID",
            "WEBHOOK_INGRESS_ENCRYPTION_KEY"}
DB_KEYS = ("DATABASE_URL", "HOOKSTRIDE_ACCOUNT_ERASURE_GO_DATABASE_URL",
           "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_DSN")


def endpoint(value):
    """Only explicit, direct verify-full URLs; no libpq endpoint overrides."""
    url = urlsplit(value)
    if (url.scheme != "postgresql" or not url.hostname or not url.username
            or not url.password or url.fragment or "," in url.netloc
            or not re.fullmatch(r"[A-Za-z0-9_.-]+", url.hostname)
            or "-pooler" in url.hostname
            or not re.fullmatch(r"/[A-Za-z0-9_]+", url.path)):
        raise ValueError("Invalid direct database URL")
    if url.port is not None and not 1 <= url.port <= 65535:
        raise ValueError("Invalid port")
    pairs = parse_qsl(url.query, strict_parsing=True, keep_blank_values=True)
    query = dict(pairs)
    if (len(query) != len(pairs) or set(query) - {"sslmode", "sslrootcert"}
            or query.get("sslmode") != "verify-full"
            or query.get("sslrootcert") != "/run/hookstride-db/ca.crt"):
        raise ValueError("Direct certificate-verified database URL required")
    return f"{url.hostname}:{url.port or 5432}/{url.path[1:]}"


def validate(values):
    if not REQUIRED <= values.keys() or values.keys() - REQUIRED - OPTIONAL:
        raise ValueError("Missing or unexpected recovery configuration fields")
    if any(not values[key] for key in REQUIRED):
        raise ValueError("Empty required recovery configuration")
    if len(values["HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_KEY"]) < 32:
        raise ValueError("Journal key is too short")
    if len(values["DJANGO_SECRET_KEY"]) < 50:
        raise ValueError("Django key is too short")
    origin = urlsplit(values["HOOKSTRIDE_FRONTEND_ORIGIN"])
    if origin.scheme != "https" or not origin.hostname or origin.username or origin.path not in ("", "/") or origin.query or origin.fragment:
        raise ValueError("HTTPS frontend origin required")
    if int(values["HOOKSTRIDE_ACCOUNT_ERASURE_FINANCIAL_RETENTION_DAYS"]) <= 0:
        raise ValueError("Approved retention required")
    UUID(values["HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID"])
    targets = tuple(endpoint(values[k]) for k in DB_KEYS)
    # Django and Go may share the application database; the journal may not.
    if targets[2].split(":")[0] in {t.split(":")[0] for t in targets[:2]}:
        raise ValueError("Journal must be on an independent database host")
    return targets


def read_env(path):
    values = {}
    for line in Path(path).read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        key, sep, value = line.partition("=")
        if not sep or key in values or not re.fullmatch(r"[A-Z_][A-Z0-9_]*", key):
            raise ValueError("Invalid or duplicate recovery environment field")
        if value != value.strip() or value.startswith(("'", '"')) or "\x00" in value:
            raise ValueError("Use literal unquoted recovery environment values")
        values[key] = value
    validate(values)
    return values


def reapply(expected, journal_id):
    # Imports remain local so configuration tests require no database drivers.
    import django
    import psycopg
    from django.core.management import call_command
    from django.db import connection

    values = {k: os.environ[k] for k in REQUIRED | OPTIONAL if k in os.environ}
    if UUID(values["HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID"]) != UUID(journal_id):
        raise ValueError("Journal identity does not match the independently recorded UUID")
    if validate(values) != tuple(expected):
        raise ValueError("Recovery endpoint does not match the independently recorded target")
    django.setup()
    from django.conf import settings

    if not settings.ACCOUNT_ERASURE_ENABLED:
        raise ValueError("Erasure command not enabled in isolated operator")
    with connection.cursor() as cursor:
        cursor.execute("SELECT current_database(), inet_server_addr()::text")
        django_db, django_addr = cursor.fetchone()
    if django_db != expected[0].split("/")[1] or not django_addr:
        raise ValueError("Unexpected Django target")
    # Never initialize a journal during recovery: missing/wrong identity must fail closed.
    with psycopg.connect(values[DB_KEYS[1]], connect_timeout=5) as go:
        go_db, go_addr = go.execute("SELECT current_database(), inet_server_addr()::text").fetchone()
        if go_db != expected[1].split("/")[1] or not go_addr:
            raise ValueError("Unexpected Go target")
        if go.execute("SELECT to_regclass('hookstride_data.projects')").fetchone()[0] is None:
            raise ValueError("Go target schema is missing")
    with psycopg.connect(values[DB_KEYS[2]], connect_timeout=5) as journal:
        journal.execute("SET TRANSACTION READ ONLY")
        journal.execute("SET LOCAL statement_timeout = '5s'")
        journal_db, journal_addr = journal.execute(
            "SELECT current_database(), inet_server_addr()::text"
        ).fetchone()
        if (journal_db != expected[2].split("/")[1] or not journal_addr
                or journal_addr in {django_addr, go_addr}):
            raise ValueError("Journal endpoint is not independent")
        identities = journal.execute("SELECT id FROM hookstride_erasure_journal_identity").fetchall()
        if identities != [(UUID(values["HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID"]),)]:
            raise ValueError("Journal identity mismatch")
        journal.execute("SELECT user_id FROM hookstride_account_erasures LIMIT 1").fetchall()
    # An outdated schema must not silently omit records. Migrate fenced stores separately.
    call_command("migrate", check_unapplied=True, interactive=False, verbosity=0)
    call_command("process_account_erasure", restore_offline=True)


def main():
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "validate-env":
            read_env(sys.argv[2])
        elif len(sys.argv) == 6 and sys.argv[1] == "reapply":
            reapply(sys.argv[2:5], sys.argv[5])
        else:
            raise ValueError("Invalid arguments")
    except Exception:
        # Driver exceptions can contain host names, credentials or data. No raw traceback.
        print("Erasure recovery gate failed; keep all writers fenced and investigate privately.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
