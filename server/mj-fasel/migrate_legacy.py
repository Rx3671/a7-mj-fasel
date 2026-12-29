"""Offline, non-destructive migration from the legacy MJ SQLite schema.

The source is opened read-only with SQLite's immutable mode. Migration writes a
new database beside the requested destination, verifies it, and publishes it
without overwriting an existing destination. Legacy subscriptions are keyed by
normalized email; only the Fernet key is read from the process environment.
"""

from __future__ import annotations

import argparse
from contextlib import closing
from dataclasses import dataclass
from datetime import datetime, timezone

UTC = timezone.utc
import hashlib
import hmac
import os
from pathlib import Path
import re
import secrets
import sqlite3
import sys
import tempfile
from typing import Any

from cryptography.fernet import Fernet


_EMAIL_RE = re.compile(r"^[^\s@]+@[^\s@]+\.[^\s@]+$")
_DEVICE_RE = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"
)
# MF remains readable only for already-redeemed legacy rows so their current
# expiry can be migrated; unused MF rows are deliberately omitted.
_CODE_RE = re.compile(
    r"^(?:MF-[0-9A-F]{32}|MJTV-(?:TRAIL-[A-Z0-9]{4}-[A-Z0-9]{5}|[A-Z0-9]{5}-[A-Z0-9]{5})|"
    r"MJ-(?:TRAIL-(?:[A-Z0-9]{4}-[A-Z0-9]{5}|[A-Z0-9]{5})|[A-Z0-9]{5}-[A-Z0-9]{5}))$"
)
_PLATFORMS = {"ios", "android", "web", "macos", "windows", "linux", "other"}
_REVOKED_OWNER = "__revoked__"
_MIGRATION_VERSION = 1


class MigrationError(Exception):
    """Safe, user-facing migration failure without account or secret details."""


@dataclass(frozen=True)
class _Code:
    code: str
    created_at: str
    used_by: str | None
    used_at: str | None
    days: int | None


@dataclass(frozen=True)
class _Subscriber:
    email: str
    uid: str
    code: str
    ends_at: str
    device_id: str | None
    platform: str | None
    device_name: str | None
    session_created: str | None


def _parse_timestamp(
    value: Any, *, nullable: bool = False, require_timezone: bool = False
) -> str | None:
    if value is None and nullable:
        return None
    if not isinstance(value, str) or not value.strip():
        raise MigrationError("Legacy database contains an invalid timestamp.")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as error:
        raise MigrationError("Legacy database contains an invalid timestamp.") from error
    if require_timezone and (parsed.tzinfo is None or parsed.utcoffset() is None):
        raise MigrationError("Legacy database contains an invalid timestamp.")
    return value


def _email(value: Any) -> str:
    if not isinstance(value, str):
        raise MigrationError("Legacy database contains an invalid account reference.")
    normalized = value.strip().lower()
    if len(normalized) > 254 or not _EMAIL_RE.fullmatch(normalized):
        raise MigrationError("Legacy database contains an invalid account reference.")
    return normalized


def _valid_device(row: sqlite3.Row) -> tuple[str, str, str, str] | None:
    device_id = row["device_id"]
    if device_id is None:
        if any(row[field] is not None for field in ("platform", "device_name", "token_digest")):
            raise MigrationError("Legacy database contains an incomplete device record.")
        return None
    platform = row["platform"]
    device_name = row["device_name"]
    old_digest = row["token_digest"]
    if (
        not isinstance(device_id, str)
        or not _DEVICE_RE.fullmatch(device_id)
        or not isinstance(platform, str)
        or platform not in _PLATFORMS
        or not isinstance(device_name, str)
        or len(device_name) > 80
        or any(not char.isprintable() or char in "<>" for char in device_name)
        or not isinstance(old_digest, str)
        or not re.fullmatch(r"[0-9a-f]{64}", old_digest)
    ):
        raise MigrationError("Legacy database contains an invalid device record.")
    created_at = _parse_timestamp(row["session_created"], nullable=True)
    created_at = created_at or datetime.now(UTC).isoformat()
    return device_id, platform, device_name, created_at


def _readonly_connection(source: Path) -> sqlite3.Connection:
    # Immutable mode guarantees that this utility will not create/update source
    # journal or WAL sidecars. It cannot safely see uncheckpointed WAL content,
    # so reject that state rather than silently migrating an incomplete copy.
    for suffix in ("-wal", "-journal"):
        sidecar = Path(f"{source}{suffix}")
        try:
            if sidecar.exists() and sidecar.stat().st_size:
                raise MigrationError(
                    "Legacy database has pending SQLite journal data; stop the service and checkpoint it first."
                )
        except OSError as error:
            raise MigrationError("Could not inspect the legacy database safely.") from error
    try:
        connection = sqlite3.connect(
            f"{source.resolve().as_uri()}?mode=ro&immutable=1", uri=True
        )
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA query_only = ON")
        return connection
    except sqlite3.Error as error:
        raise MigrationError("Could not open the legacy database read-only.") from error


def _read_legacy(
    source: Path,
) -> tuple[list[_Code], list[_Subscriber], dict[str, str], dict[str, str]]:
    if not source.is_file():
        raise MigrationError("Legacy source must be an existing database file.")
    db = _readonly_connection(source)
    try:
        tables = {
            row[0]
            for row in db.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            )
        }
        if not {"license_codes", "subscribers"}.issubset(tables):
            raise MigrationError("Legacy database schema is not recognized.")

        code_columns = {row[1] for row in db.execute("PRAGMA table_info(license_codes)")}
        subscriber_columns = {
            row[1] for row in db.execute("PRAGMA table_info(subscribers)")
        }
        required_codes = {"code", "created_at", "used_by", "used_at"}
        required_subscribers = {
            "email", "code", "ends_at", "device_id", "platform", "device_name",
            "token_digest", "session_created",
        }
        if not required_codes.issubset(code_columns) or not required_subscribers.issubset(
            subscriber_columns
        ):
            raise MigrationError("Legacy database schema is not recognized.")

        days_sql = "days" if "days" in code_columns else "NULL AS days"
        code_rows = db.execute(
            f"SELECT code, created_at, used_by, used_at, {days_sql} FROM license_codes"
        ).fetchall()
        raw_subscribers = db.execute(
            "SELECT email, code, ends_at, device_id, platform, device_name, "
            "token_digest, session_created FROM subscribers"
        ).fetchall()

        codes: list[_Code] = []
        code_by_raw: dict[str, _Code] = {}
        for row in code_rows:
            code = row["code"]
            if (
                isinstance(code, str)
                and code.strip().upper().startswith("MF-")
                and row["used_by"] is None
            ):
                continue
            if (
                not isinstance(code, str)
                or code != code.strip().upper()
                or not _CODE_RE.fullmatch(code)
            ):
                raise MigrationError("Legacy database contains an invalid license code.")
            if code in code_by_raw:
                raise MigrationError("Legacy database contains duplicate license codes.")
            created_at = _parse_timestamp(row["created_at"])
            used_at = _parse_timestamp(row["used_at"], nullable=True)
            used_by = row["used_by"]
            if used_by is not None and used_by != _REVOKED_OWNER:
                used_by = _email(used_by)
            days = row["days"]
            if days is not None and (type(days) is not int or not 1 <= days <= 3650):
                raise MigrationError("Legacy database contains an invalid license term.")
            item = _Code(code, created_at, used_by, used_at, days)
            codes.append(item)
            code_by_raw[code] = item

        subscriber_rows: list[tuple[sqlite3.Row, str, str]] = []
        emails: set[str] = set()
        used_by_emails = {
            code.used_by for code in codes
            if code.used_by is not None and code.used_by != _REVOKED_OWNER
        }
        for row in raw_subscribers:
            email = _email(row["email"])
            if email in emails:
                raise MigrationError("Legacy database contains duplicate subscribers.")
            emails.add(email)
            code = row["code"]
            if not isinstance(code, str) or code not in code_by_raw:
                raise MigrationError("A subscriber references an unknown license code.")
            ends_at = _parse_timestamp(row["ends_at"], require_timezone=True)
            subscriber_rows.append((row, email, ends_at))
            used_by_emails.add(email)

        # The MJ subscription database uses normalized email as its account
        # principal. Firebase user-directory lookups are not part of migration.
        uid_by_email = {email: email for email in used_by_emails}

        subscribers: list[_Subscriber] = []
        for row, email, ends_at in subscriber_rows:
            uid = uid_by_email[email]
            code = row["code"]
            code_record = code_by_raw[code]
            if code_record.used_by != email:
                raise MigrationError("Legacy subscriber and license ownership do not match.")
            device = _valid_device(row)
            subscribers.append(
                _Subscriber(
                    email=email,
                    uid=uid,
                    code=code,
                    ends_at=ends_at,
                    device_id=device[0] if device else None,
                    platform=device[1] if device else None,
                    device_name=device[2] if device else None,
                    session_created=device[3] if device else None,
                )
            )

        # Every code owner must point to a verified Firebase UID unless revoked.
        for code in codes:
            if code.used_by not in (None, _REVOKED_OWNER) and code.used_by not in uid_by_email:
                raise MigrationError(
                    "A redeemed license owner could not be mapped; no destination was created."
                )
        if "app_settings" in tables:
            settings_columns = {
                row[1] for row in db.execute("PRAGMA table_info(app_settings)")
            }
            if not {"key", "value"}.issubset(settings_columns):
                raise MigrationError("Legacy app settings schema is not recognized.")
            settings_rows = db.execute("SELECT key, value FROM app_settings").fetchall()
            settings: dict[str, str] = {}
            for row in settings_rows:
                key, value = row["key"], row["value"]
                if not isinstance(key, str) or not key or not isinstance(value, str):
                    raise MigrationError("Legacy database contains invalid app settings.")
                settings[key] = value
        else:
            settings = {}
        return codes, subscribers, settings, uid_by_email
    except sqlite3.Error as error:
        raise MigrationError("Could not read the legacy database safely.") from error
    finally:
        db.close()


def _create_schema(db: sqlite3.Connection) -> None:
    db.executescript(
        """
        PRAGMA foreign_keys = ON;
        CREATE TABLE license_codes (
            digest TEXT PRIMARY KEY,
            encrypted TEXT NOT NULL,
            created_at TEXT NOT NULL,
            used_by TEXT,
            used_at TEXT,
            device_id TEXT,
            device_platform TEXT,
            device_name TEXT,
            days INTEGER
        );
        CREATE TABLE subscribers (
            uid TEXT PRIMARY KEY,
            email TEXT NOT NULL,
            code_digest TEXT REFERENCES license_codes(digest),
            ends_at TEXT NOT NULL
        );
        CREATE TABLE registered_devices (
            uid TEXT NOT NULL,
            device_id TEXT NOT NULL,
            platform TEXT NOT NULL,
            device_name TEXT NOT NULL,
            token_digest TEXT NOT NULL,
            created_at TEXT NOT NULL,
            last_seen TEXT NOT NULL,
            PRIMARY KEY (uid, device_id)
        );
        CREATE INDEX devices_by_user
            ON registered_devices(uid, created_at, device_id);
        CREATE TABLE streaming_devices (
            uid TEXT PRIMARY KEY,
            device_id TEXT NOT NULL,
            FOREIGN KEY (uid, device_id)
                REFERENCES registered_devices(uid, device_id) ON DELETE CASCADE
        );
        CREATE TABLE stream_leases (
            uid TEXT PRIMARY KEY,
            device_id TEXT NOT NULL,
            lease_id TEXT NOT NULL,
            expires_at TEXT NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY (uid, device_id)
                REFERENCES registered_devices(uid, device_id) ON DELETE CASCADE
        );
        CREATE INDEX leases_by_expiry ON stream_leases(expires_at);
        CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE schema_migrations (
            version INTEGER PRIMARY KEY,
            applied_at TEXT NOT NULL
        );
        """
    )


def _digest_code(code: str, digest_key: bytes) -> str:
    return hmac.digest(digest_key, code.encode("utf-8"), "sha256").hex()


def _digest_session(secret: str, digest_key: bytes) -> str:
    return hmac.digest(digest_key, secret.encode("ascii"), "sha256").hex()


def _write_destination(
    destination: Path,
    codes: list[_Code],
    subscribers: list[_Subscriber],
    settings: dict[str, str],
    uid_by_email: dict[str, str],
    *,
    cipher: Fernet,
    digest_key: bytes,
) -> None:
    handle, temp_name = tempfile.mkstemp(
        prefix=f".{destination.name}.migration-",
        suffix=".tmp",
        dir=destination.parent,
    )
    os.close(handle)
    temp_path = Path(temp_name)
    try:
        now = datetime.now(UTC).isoformat()
        with closing(sqlite3.connect(temp_path)) as db, db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA foreign_keys = ON")
            db.execute("BEGIN IMMEDIATE")
            _create_schema(db)
            device_by_email = {
                item.email.strip().lower(): item
                for item in subscribers
                if item.device_id is not None
            }
            digest_by_code: dict[str, str] = {}
            for item in codes:
                digest = _digest_code(item.code, digest_key)
                if digest in digest_by_code.values():
                    raise MigrationError("A code digest collision occurred.")
                digest_by_code[item.code] = digest
                used_by_uid = (
                    item.used_by
                    if item.used_by == _REVOKED_OWNER or item.used_by is None
                    else uid_by_email.get(item.used_by)
                )
                if item.used_by not in (None, _REVOKED_OWNER) and used_by_uid is None:
                    raise MigrationError("A code owner mapping is missing.")
                redeemed = (
                    device_by_email.get(item.used_by)
                    if item.used_by is not None
                    else None
                )
                if redeemed is not None and redeemed.code != item.code:
                    redeemed = None
                db.execute(
                    "INSERT INTO license_codes "
                    "(digest, encrypted, created_at, used_by, used_at, device_id, "
                    "device_platform, device_name, days) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        digest,
                        cipher.encrypt(item.code.encode("utf-8")).decode("ascii"),
                        item.created_at,
                        used_by_uid,
                        item.used_at,
                        redeemed.device_id if redeemed else None,
                        redeemed.platform if redeemed else None,
                        redeemed.device_name if redeemed else None,
                        item.days,
                    ),
                )

            registered: set[tuple[str, str]] = set()
            for item in subscribers:
                code_digest = digest_by_code[item.code]
                db.execute(
                    "INSERT INTO subscribers(uid, email, code_digest, ends_at) "
                    "VALUES (?, ?, ?, ?)",
                    (item.uid, item.email, code_digest, item.ends_at),
                )
                if item.device_id is None:
                    continue
                identity = (item.uid, item.device_id)
                if identity in registered:
                    raise MigrationError("Duplicate device registrations were found.")
                registered.add(identity)
                session_secret = secrets.token_urlsafe(32)
                db.execute(
                    "INSERT INTO registered_devices "
                    "(uid, device_id, platform, device_name, token_digest, created_at, last_seen) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (
                        item.uid,
                        item.device_id,
                        item.platform,
                        item.device_name,
                        _digest_session(session_secret, digest_key),
                        item.session_created or now,
                        item.session_created or now,
                    ),
                )
                # Old install tokens are deliberately not copied. The fresh,
                # unreturned digest above requires the client to authenticate again.
                db.execute(
                    "INSERT INTO streaming_devices(uid, device_id) VALUES (?, ?)",
                    identity,
                )
            for key, value in settings.items():
                db.execute(
                    "INSERT INTO app_settings(key, value) VALUES (?, ?)",
                    (key, value),
                )
            db.execute(
                "INSERT INTO schema_migrations(version, applied_at) VALUES (?, ?)",
                (_MIGRATION_VERSION, now),
            )
            violations = db.execute("PRAGMA foreign_key_check").fetchall()
            if violations:
                raise MigrationError("Destination foreign-key verification failed.")
            integrity = db.execute("PRAGMA integrity_check").fetchone()[0]
            if integrity != "ok":
                raise MigrationError("Destination integrity verification failed.")
            db.commit()
        # Close/commit happened above. Publishing via a hard link is atomic and
        # fails rather than replacing a destination created concurrently.
        try:
            os.link(temp_path, destination)
        except FileExistsError as error:
            raise MigrationError("Destination already exists; it was not changed.") from error
        except OSError as error:
            raise MigrationError(
                "Could not atomically publish the destination; no destination was changed."
            ) from error
    except BaseException:
        for suffix in ("", "-journal", "-wal", "-shm"):
            try:
                Path(f"{temp_path}{suffix}").unlink(missing_ok=True)
            except OSError:
                pass
        raise
    else:
        # The destination is a complete hard link. Removing the temporary name
        # leaves only the requested database file.
        temp_path.unlink(missing_ok=True)


def migrate_legacy(
    source: str | os.PathLike[str],
    destination: str | os.PathLike[str],
    *,
    code_key: bytes | str,
) -> None:
    """Migrate a quiescent legacy database without modifying its source."""
    source_path = Path(source).expanduser()
    destination_path = Path(destination).expanduser()
    # Resolve source symlinks before checking SQLite sidecars; immutable SQLite
    # must never overlook a live WAL next to the real database target.
    source_path = source_path.resolve()
    if not destination_path.is_absolute():
        destination_path = destination_path.resolve()
    if source_path == destination_path.resolve():
        raise MigrationError("Source and destination must be different files.")
    if os.path.lexists(destination_path):
        raise MigrationError("Destination already exists; it was not changed.")
    if not destination_path.parent.is_dir():
        raise MigrationError("Destination parent directory must already exist.")
    try:
        encoded_key = code_key.encode("ascii") if isinstance(code_key, str) else code_key
        cipher = Fernet(encoded_key)
        key = encoded_key
    except (ValueError, TypeError, UnicodeEncodeError) as error:
        raise MigrationError("The configured code-encryption key is invalid.") from error
    digest_key = hmac.digest(key, b"mj-fasel-v1", hashlib.sha256)

    codes, subscribers, settings, uid_by_email = _read_legacy(source_path)
    _write_destination(
        destination_path,
        codes,
        subscribers,
        settings,
        uid_by_email,
        cipher=cipher,
        digest_key=digest_key,
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Create a separate new-schema copy of a legacy MJ SQLite database."
    )
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--destination", required=True, type=Path)
    args = parser.parse_args(argv)
    key = os.environ.get("MJ_FASEL_CODE_KEY", "")
    if not key:
        print("Migration failed: MJ_FASEL_CODE_KEY must be configured.", file=sys.stderr)
        return 2
    try:
        migrate_legacy(args.source, args.destination, code_key=key)
    except MigrationError as error:
        print(f"Migration failed: {error}", file=sys.stderr)
        return 2
    except Exception:
        # Never render tracebacks from SQLite or crypto internals at
        # the command line; they may contain addresses or other private data.
        print("Migration failed: an unexpected error occurred.", file=sys.stderr)
        return 2
    print("Migration completed and verified.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
