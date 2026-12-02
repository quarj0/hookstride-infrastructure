import importlib.util
import tempfile
import unittest
from pathlib import Path
from uuid import uuid4

spec = importlib.util.spec_from_file_location(
    "erasure_gate", Path(__file__).resolve().parents[1] / "recovery/erasure_gate.py"
)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


def fixture():
    def dsn(host, db):
        return f"postgresql://user:synthetic@{host}/{db}?sslmode=verify-full&sslrootcert=/run/hookstride-db/ca.crt"
    return {
        "DATABASE_URL": dsn("django.example.test", "hookstride_recovery"),
        "HOOKSTRIDE_ACCOUNT_ERASURE_GO_DATABASE_URL": dsn("go.example.test", "go_recovery"),
        "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_DSN": dsn("ledger.example.test", "ledger"),
        "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_KEY": "k" * 64,
        "HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID": str(uuid4()),
        "HOOKSTRIDE_ACCOUNT_ERASURE_FINANCIAL_RETENTION_DAYS": "365",
        "HOOKSTRIDE_FRONTEND_ORIGIN": "https://example.test",
        "DJANGO_SECRET_KEY": "s" * 64,
        "DJANGO_ALLOWED_HOSTS": "example.test",
    }


class GateTests(unittest.TestCase):
    def test_good_configuration(self):
        self.assertEqual(gate.validate(fixture()), (
            "django.example.test:5432/hookstride_recovery",
            "go.example.test:5432/go_recovery", "ledger.example.test:5432/ledger",
        ))

    def test_shared_application_database_with_distinct_roles(self):
        values = fixture()
        values[gate.DB_KEYS[1]] = values[gate.DB_KEYS[0]].replace(
            "://user:", "://go_role:"
        )
        django, go, journal = gate.validate(values)
        self.assertEqual(django, go)
        self.assertNotEqual(django, journal)
        for dsn in (values[gate.DB_KEYS[0]], values[gate.DB_KEYS[0]].replace(
            "/hookstride_recovery?", "/other_ledger?"
        )):
            values[gate.DB_KEYS[2]] = dsn
            with self.assertRaises(ValueError):
                gate.validate(values)

    def test_explicit_port_is_part_of_pinned_endpoint(self):
        value = fixture()["DATABASE_URL"].replace("django.example.test/", "django.example.test:5433/")
        self.assertEqual(gate.endpoint(value), "django.example.test:5433/hookstride_recovery")

    def test_same_host_journal_and_missing_tls_are_rejected(self):
        for replacement in (
            "postgresql://user:pw@django.example.test/ledger?sslmode=verify-full&sslrootcert=/run/hookstride-db/ca.crt",
            "postgresql://user:pw@ledger.example.test/ledger?sslmode=require",
        ):
            with self.subTest(replacement=replacement):
                values = fixture()
                values[gate.DB_KEYS[2]] = replacement
                with self.assertRaises(ValueError):
                    gate.validate(values)

    def test_dsn_overrides_duplicates_poolers_and_multihost_rejected(self):
        original = fixture()["DATABASE_URL"]
        for candidate in (
            original + "&host=production.example.test",
            original + "&sslmode=disable",
            original.replace("django.example.test", "django-pooler.example.test"),
            original.replace("django.example.test", "a.example.test,b.example.test"),
        ):
            with self.subTest(candidate=candidate):
                with self.assertRaises(ValueError):
                    gate.endpoint(candidate)

    def test_bad_identity_retention_and_unrelated_secrets_rejected(self):
        for field, value in (
            ("HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID", "wrong"),
            ("HOOKSTRIDE_ACCOUNT_ERASURE_FINANCIAL_RETENTION_DAYS", "0"),
            ("RESEND_API_KEY", "synthetic"),
        ):
            values = fixture()
            values[field] = value
            with self.assertRaises(ValueError):
                gate.validate(values)

    def test_env_file_duplicate_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "operator.env"
            path.write_text("\n".join(f"{k}={v}" for k, v in fixture().items()))
            gate.read_env(path)
            with path.open("a") as stream:
                stream.write("\nDATABASE_URL=duplicate")
            with self.assertRaises(ValueError):
                gate.read_env(path)


if __name__ == "__main__":
    unittest.main()
