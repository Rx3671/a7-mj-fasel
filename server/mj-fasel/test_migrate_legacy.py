"""Regression coverage for the offline legacy MJ database migration."""

from __future__ import annotations

from contextlib import closing
from datetime import datetime, timezone
import hashlib

UTC = timezone.utc
import hmac
import importlib.util
from pathlib import Path
import sqlite3
import sys
import unittest

from cryptography.fernet import Fernet


_SOURCE = Path(__file__).with_name("migrate_legacy.py")
_SPEC = importlib.util.spec_from_file_location("mj_fasel_migrate_legacy", _SOURCE)
assert _SPEC is not None and _SPEC.loader is not None
migrate_legacy = importlib.util.module_from_spec(_SPEC)
sys.modules[_SPEC.name] = migrate_legacy
_SPEC.loader.exec_module(migrate_legacy)


class LegacyMigrationTest(unittest.TestCase):
    def setUp(self) -> None:
        import tempfile

        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "legacy.sqlite3"
        self.destination = self.root / "new.sqlite3"
        self.key = Fernet.generate_key()
        self.code = "MJ-AAAAA-BBBBB"
        self.unused_code = "MJ-TRAIL-CCCCC"
        self.unused_mf_code = "MF-" + "F" * 32
        self.old_token_digest = "a" * 64
        self._create_source()
        self.source_bytes = self.source.read_bytes()

    def _create_source(self, *, malformed_code: bool = False) -> None:
        with closing(sqlite3.connect(self.source)) as db, db:
            db.executescript(
                """
                CREATE TABLE license_codes (
                    code TEXT PRIMARY KEY,
                    created_at TEXT NOT NULL,
                    used_by TEXT,
                    used_at TEXT,
                    days INTEGER
                );
                CREATE TABLE subscribers (
                    email TEXT PRIMARY KEY,
                    code TEXT NOT NULL,
                    ends_at TEXT NOT NULL,
                    device_id TEXT,
                    platform TEXT,
                    device_name TEXT,
                    token_digest TEXT,
                    session_created TEXT
                );
                CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                """
            )
            code = "BAD-CODE" if malformed_code else self.code
            db.execute(
                "INSERT INTO license_codes(code, created_at, used_by, used_at, days) "
                "VALUES (?, ?, ?, ?, ?)",
                (
                    code,
                    "2025-05-01T11:00:00+00:00",
                    "member@example.test",
                    "2025-05-02T11:00:00+00:00",
                    14,
                ),
            )
            db.execute(
                "INSERT INTO license_codes(code, created_at, used_by, used_at, days) "
                "VALUES (?, ?, NULL, NULL, ?)",
                (self.unused_code, "2025-05-03T11:00:00+00:00", 3),
            )
            db.execute(
                "INSERT INTO license_codes(code, created_at, used_by, used_at, days) "
                "VALUES (?, ?, NULL, NULL, ?)",
                (self.unused_mf_code, "2025-05-03T12:00:00+00:00", 30),
            )
            db.execute(
                "INSERT INTO license_codes(code, created_at, used_by, used_at, days) "
                "VALUES (?, ?, ?, ?, NULL)",
                (
                    "MJ-DDDDD-EEEEE",
                    "2025-05-04T11:00:00+00:00",
                    "__revoked__",
                    "2025-05-05T11:00:00+00:00",
                ),
            )
            db.execute(
                "INSERT INTO subscribers VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    "Member@Example.Test",
                    code,
                    "2026-07-09T16:30:00+00:00",
                    "123e4567-e89b-42d3-a456-426614174000",
                    "ios",
                    "Test iPhone",
                    self.old_token_digest,
                    "2025-05-06T12:30:00+00:00",
                ),
            )
            db.execute("INSERT INTO app_settings VALUES (?, ?)", ("local_mode", "1"))
            db.execute(
                "INSERT INTO app_settings VALUES (?, ?)",
                ("user_message", "إعداد محفوظ"),
            )

    def test_migrates_rows_without_changing_source_or_exposing_old_sessions(self) -> None:
        migrate_legacy.migrate_legacy(
            self.source,
            self.destination,
            code_key=self.key,
        )

        self.assertEqual(self.source.read_bytes(), self.source_bytes)
        self.assertTrue(self.destination.is_file())
        cipher = Fernet(self.key)
        digest_key = hmac.digest(self.key, b"mj-fasel-v1", hashlib.sha256)
        expected_digest = hmac.digest(
            digest_key, self.code.encode("utf-8"), "sha256"
        ).hex()
        with closing(sqlite3.connect(self.destination)) as db, db:
            db.row_factory = sqlite3.Row
            subscriber = db.execute("SELECT * FROM subscribers").fetchone()
            self.assertEqual(subscriber["uid"], "member@example.test")
            self.assertEqual(subscriber["email"], "member@example.test")
            self.assertEqual(subscriber["ends_at"], "2026-07-09T16:30:00+00:00")
            self.assertEqual(subscriber["code_digest"], expected_digest)

            codes = db.execute(
                "SELECT digest, encrypted, used_by, used_at, days "
                "FROM license_codes ORDER BY created_at"
            ).fetchall()
            self.assertEqual(len(codes), 3)
            self.assertNotIn(
                self.unused_mf_code,
                [cipher.decrypt(row["encrypted"].encode()).decode() for row in codes],
            )
            self.assertEqual(cipher.decrypt(codes[0]["encrypted"].encode()).decode(), self.code)
            self.assertEqual(codes[0]["digest"], expected_digest)
            self.assertEqual(codes[0]["used_by"], "member@example.test")
            self.assertEqual(codes[0]["days"], 14)
            self.assertEqual(codes[1]["days"], 3)
            self.assertEqual(codes[2]["used_by"], "__revoked__")

            registered = db.execute("SELECT * FROM registered_devices").fetchone()
            self.assertEqual(registered["device_id"], "123e4567-e89b-42d3-a456-426614174000")
            self.assertEqual(registered["platform"], "ios")
            self.assertEqual(registered["device_name"], "Test iPhone")
            self.assertNotEqual(registered["token_digest"], self.old_token_digest)
            self.assertRegex(registered["token_digest"], r"^[a-f0-9]{64}$")
            self.assertEqual(
                tuple(db.execute("SELECT uid, device_id FROM streaming_devices").fetchone()),
                ("member@example.test", "123e4567-e89b-42d3-a456-426614174000"),
            )
            self.assertEqual(db.execute("SELECT count(*) FROM stream_leases").fetchone()[0], 0)
            self.assertEqual(
                dict(db.execute("SELECT key, value FROM app_settings")),
                {"local_mode": "1", "user_message": "إعداد محفوظ"},
            )
            self.assertEqual(
                db.execute("PRAGMA foreign_key_check").fetchall(), []
            )
            self.assertEqual(db.execute("PRAGMA integrity_check").fetchone()[0], "ok")

    def test_migrates_mjtv_code_and_preserves_redeemed_mf_history(self) -> None:
        self.source.unlink()
        self.code = "MJTV-ABCDE-12345"
        self._create_source()
        migrate_legacy.migrate_legacy(
            self.source, self.destination, code_key=self.key
        )
        with closing(sqlite3.connect(self.destination)) as db, db:
            db.row_factory = sqlite3.Row
            subscriber = db.execute("SELECT * FROM subscribers").fetchone()
            self.assertEqual(subscriber["uid"], "member@example.test")
            self.assertEqual(subscriber["ends_at"], "2026-07-09T16:30:00+00:00")

        self.source.unlink()
        self.destination.unlink()
        self.code = "MF-" + "A" * 32
        self._create_source()
        migrate_legacy.migrate_legacy(
            self.source, self.destination, code_key=self.key
        )
        with closing(sqlite3.connect(self.destination)) as db, db:
            db.row_factory = sqlite3.Row
            subscriber = db.execute("SELECT * FROM subscribers").fetchone()
            code = db.execute("SELECT * FROM license_codes WHERE used_by IS NOT NULL").fetchone()
            self.assertEqual(subscriber["ends_at"], "2026-07-09T16:30:00+00:00")
            self.assertIsNotNone(code)

    def test_mismatched_code_owner_fails_without_destination(self) -> None:
        with closing(sqlite3.connect(self.source)) as db, db:
            db.execute(
                "UPDATE license_codes SET used_by=? WHERE code=?",
                ("different@example.test", self.code),
            )
        before = self.source.read_bytes()
        with self.assertRaises(migrate_legacy.MigrationError):
            migrate_legacy.migrate_legacy(
                self.source,
                self.destination,
                code_key=self.key,
            )
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.source.read_bytes(), before)
        self.assertFalse(list(self.root.glob(".new.sqlite3.migration-*.tmp")))

    def test_malformed_device_fails_without_destination(self) -> None:
        with closing(sqlite3.connect(self.source)) as db, db:
            db.execute(
                "UPDATE subscribers SET device_id=?",
                ("not-a-uuid",),
            )
        before = self.source.read_bytes()
        with self.assertRaises(migrate_legacy.MigrationError):
            migrate_legacy.migrate_legacy(
                self.source,
                self.destination,
                code_key=self.key,
            )
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.source.read_bytes(), before)

    def test_malformed_legacy_code_fails_without_destination(self) -> None:
        self.source.unlink()
        self._create_source(malformed_code=True)
        before = self.source.read_bytes()
        with self.assertRaises(migrate_legacy.MigrationError):
            migrate_legacy.migrate_legacy(
                self.source,
                self.destination,
                code_key=self.key,
            )
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.source.read_bytes(), before)

    def test_existing_destination_is_never_overwritten(self) -> None:
        sentinel = b"existing destination must remain untouched"
        self.destination.write_bytes(sentinel)
        with self.assertRaises(migrate_legacy.MigrationError):
            migrate_legacy.migrate_legacy(
                self.source,
                self.destination,
                code_key=self.key,
            )
        self.assertEqual(self.destination.read_bytes(), sentinel)
        self.assertEqual(self.source.read_bytes(), self.source_bytes)

    def test_source_and_destination_must_be_different(self) -> None:
        with self.assertRaises(migrate_legacy.MigrationError):
            migrate_legacy.migrate_legacy(
                self.source,
                self.source,
                code_key=self.key,
            )
        self.assertEqual(self.source.read_bytes(), self.source_bytes)

    def test_legacy_schema_without_optional_days_is_supported(self) -> None:
        source = self.root / "legacy-without-days.sqlite3"
        destination = self.root / "new-without-days.sqlite3"
        code = "MJ-FFFFF-GGGGG"
        with closing(sqlite3.connect(source)) as db, db:
            db.executescript(
                """
                CREATE TABLE license_codes (
                    code TEXT PRIMARY KEY, created_at TEXT NOT NULL,
                    used_by TEXT, used_at TEXT
                );
                CREATE TABLE subscribers (
                    email TEXT PRIMARY KEY, code TEXT NOT NULL,
                    ends_at TEXT NOT NULL, device_id TEXT, platform TEXT,
                    device_name TEXT, token_digest TEXT, session_created TEXT
                );
                """
            )
            db.execute(
                "INSERT INTO license_codes VALUES (?, ?, ?, ?)",
                (code, "2025-01-01T00:00:00+00:00", "member@example.test", "2025-01-02T00:00:00+00:00"),
            )
            db.execute(
                "INSERT INTO subscribers VALUES (?, ?, ?, NULL, NULL, NULL, NULL, NULL)",
                ("member@example.test", code, "2026-01-01T00:00:00+00:00"),
            )
        source_bytes = source.read_bytes()
        migrate_legacy.migrate_legacy(
            source,
            destination,
            code_key=self.key,
        )
        self.assertEqual(source.read_bytes(), source_bytes)
        with closing(sqlite3.connect(destination)) as db, db:
            self.assertIsNone(
                db.execute("SELECT days FROM license_codes WHERE encrypted IS NOT NULL").fetchone()[0]
            )

    def test_invalid_fernet_key_fails_without_destination(self) -> None:
        with self.assertRaises(migrate_legacy.MigrationError):
            migrate_legacy.migrate_legacy(
                self.source,
                self.destination,
                code_key=b"not-a-fernet-key",
            )
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.source.read_bytes(), self.source_bytes)


if __name__ == "__main__":
    unittest.main()
