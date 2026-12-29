import calendar
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

UTC = timezone.utc
import hashlib
import hmac
import os
import re
import secrets
import sqlite3
from pathlib import Path
from uuid import UUID

from cryptography.fernet import Fernet
import firebase_admin
from firebase_admin import auth
from flask import Flask, abort, g, jsonify, make_response, request, send_from_directory

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 4096
firebase_admin.initialize_app(options={"projectId": os.environ["FIREBASE_PROJECT_ID"]})
key = os.environ["MJ_FASEL_CODE_KEY"].encode()
cipher = Fernet(key)
digest_key = hmac.digest(key, b"mj-fasel-v1", hashlib.sha256)
database = os.environ["MJ_FASEL_DB"]
public_origin = os.environ["MJ_FASEL_ORIGIN"].rstrip("/")
auth_domain = os.environ["FIREBASE_AUTH_DOMAIN"]
LICENSE_CODE_RE = re.compile(
    r"(?:MJTV-(?:TRAIL-[A-Z0-9]{4}-[A-Z0-9]{5}|[A-Z0-9]{5}-[A-Z0-9]{5})|"
    r"MJ-(?:TRAIL-(?:[A-Z0-9]{4}-[A-Z0-9]{5}|[A-Z0-9]{5})|"
    r"[A-Z0-9]{5}-[A-Z0-9]{5}))"
)
admin_user = os.environ.get("MJ_FASEL_ADMIN_USER", "")
admin_password = os.environ.get("MJ_FASEL_ADMIN_PASS", "")
if not admin_user or len(admin_user) > 128 or len(admin_password) < 13:
    raise RuntimeError("MJ_FASEL_ADMIN_USER and a 13+ character MJ_FASEL_ADMIN_PASS are required")
ADMIN_SESSION_SECONDS = 8 * 60 * 60
ADMIN_LOGIN_WINDOW_SECONDS = 15 * 60
ADMIN_LOGIN_MAX_ATTEMPTS = 8
if not public_origin.startswith("https://"):
    raise RuntimeError("MJ_FASEL_ORIGIN must use HTTPS")
if not re.fullmatch(r"[a-zA-Z0-9.-]+", auth_domain):
    raise RuntimeError("Invalid FIREBASE_AUTH_DOMAIN")


def next_month(moment):
    year, month = moment.year + (moment.month == 12), moment.month % 12 + 1
    return moment.replace(year=year, month=month,
                          day=min(moment.day, calendar.monthrange(year, month)[1]))


@contextmanager
def store(write=False):
    db = sqlite3.connect(database, timeout=10)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys = ON")
    try:
        if write:
            db.execute("BEGIN IMMEDIATE")
        yield db
        db.commit()
    except BaseException:
        db.rollback()
        raise
    finally:
        db.close()


def purge_unused_mf_codes(db):
    """Remove unused legacy MF licenses without changing redeemed history."""
    rows = db.execute(
        "SELECT digest, encrypted FROM license_codes WHERE used_by IS NULL"
    ).fetchall()
    removed = 0
    for row in rows:
        try:
            code = cipher.decrypt(row["encrypted"].encode()).decode()
        except Exception:
            continue
        if code.strip().upper().startswith("MF-"):
            result = db.execute(
                "DELETE FROM license_codes WHERE digest=? AND used_by IS NULL",
                (row["digest"],),
            )
            removed += result.rowcount
    return removed


with store() as db:
    db.executescript("""
        PRAGMA journal_mode = WAL;
        CREATE TABLE IF NOT EXISTS license_codes (
            digest TEXT PRIMARY KEY, encrypted TEXT NOT NULL,
            created_at TEXT NOT NULL, used_by TEXT, used_at TEXT, days INTEGER
        );
        CREATE TABLE IF NOT EXISTS subscribers (
            uid TEXT PRIMARY KEY, email TEXT NOT NULL,
            code_digest TEXT REFERENCES license_codes(digest), ends_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS attempts (
            uid TEXT NOT NULL, timestamp INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS attempts_by_user ON attempts(uid, timestamp);
        CREATE TABLE IF NOT EXISTS device_sessions (
            uid TEXT PRIMARY KEY, device_id TEXT NOT NULL,
            platform TEXT NOT NULL, device_name TEXT NOT NULL,
            token_digest TEXT NOT NULL, created_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS registered_devices (
            uid TEXT NOT NULL, device_id TEXT NOT NULL,
            platform TEXT NOT NULL, device_name TEXT NOT NULL,
            token_digest TEXT NOT NULL, created_at TEXT NOT NULL,
            last_seen TEXT NOT NULL,
            PRIMARY KEY (uid, device_id)
        );
        CREATE INDEX IF NOT EXISTS devices_by_user
            ON registered_devices(uid, created_at, device_id);
        CREATE TABLE IF NOT EXISTS streaming_devices (
            uid TEXT PRIMARY KEY, device_id TEXT NOT NULL,
            FOREIGN KEY (uid, device_id)
                REFERENCES registered_devices(uid, device_id) ON DELETE CASCADE
        );
        CREATE TABLE IF NOT EXISTS stream_leases (
            uid TEXT PRIMARY KEY, device_id TEXT NOT NULL, lease_id TEXT NOT NULL,
            expires_at TEXT NOT NULL, created_at TEXT NOT NULL,
            FOREIGN KEY (uid, device_id)
                REFERENCES registered_devices(uid, device_id) ON DELETE CASCADE
        );
        CREATE INDEX IF NOT EXISTS leases_by_expiry ON stream_leases(expires_at);
        CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY, value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS schema_migrations (
            version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS admin_sessions (
            token_digest TEXT PRIMARY KEY, csrf_digest TEXT NOT NULL,
            created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS admin_sessions_expiry ON admin_sessions(expires_at);
        CREATE TABLE IF NOT EXISTS admin_login_attempts (
            timestamp INTEGER NOT NULL
        );
    """)
    # Serialize migration startup when multiple WSGI workers import this module.
    db.execute("BEGIN IMMEDIATE")
    # Existing installations may have been created before device binding.
    columns = {row[1] for row in db.execute("PRAGMA table_info(license_codes)")}
    for name, sql_type in (
        ("device_id", "TEXT"),
        ("device_platform", "TEXT"),
        ("device_name", "TEXT"),
        ("days", "INTEGER"),
    ):
        if name not in columns:
            db.execute(f"ALTER TABLE license_codes ADD COLUMN {name} {sql_type}")

    # One-time upgrade of the former single-device table. The marker prevents
    # a deleted legacy device from being resurrected on a later service restart.
    migrated = db.execute("SELECT 1 FROM schema_migrations WHERE version=1").fetchone()
    if migrated is None:
        legacy_columns = {row[1] for row in db.execute("PRAGMA table_info(device_sessions)")}
        if {"uid", "device_id", "platform", "device_name", "token_digest", "created_at"} <= legacy_columns:
            db.execute("""INSERT OR IGNORE INTO registered_devices
                       (uid, device_id, platform, device_name, token_digest, created_at, last_seen)
                       SELECT uid, device_id, platform, device_name, token_digest, created_at, created_at
                       FROM device_sessions""")
        db.execute("INSERT INTO schema_migrations(version, applied_at) VALUES (1, ?)",
                   (datetime.now(UTC).isoformat(),))
    if db.execute("SELECT 1 FROM schema_migrations WHERE version=2").fetchone() is None:
        purge_unused_mf_codes(db)
        db.execute(
            "INSERT INTO schema_migrations(version, applied_at) VALUES (2, ?)",
            (datetime.now(UTC).isoformat(),),
        )
    db.execute("""INSERT OR IGNORE INTO streaming_devices(uid, device_id)
               SELECT d.uid, d.device_id FROM registered_devices d
               WHERE NOT EXISTS (SELECT 1 FROM streaming_devices s WHERE s.uid=d.uid)
                 AND NOT EXISTS (SELECT 1 FROM registered_devices earlier
                                 WHERE earlier.uid=d.uid AND
                                   (earlier.created_at < d.created_at OR
                                    (earlier.created_at = d.created_at AND
                                     earlier.device_id < d.device_id)))""")


@app.before_request
def authorize():
    if request.path.startswith("/mj-fasel/admin/"):
        if request.endpoint in {
            "dashboard", "dashboard_asset", "admin_login", "admin_logout", "admin_session",
        }:
            return
        raw = request.cookies.get("mj_fasel_admin", "")
        if not re.fullmatch(r"[A-Za-z0-9_-]{43}", raw):
            abort(401)
        digest = hashlib.sha256(raw.encode()).hexdigest()
        now = int(datetime.now(UTC).timestamp())
        with store(write=True) as db:
            db.execute("DELETE FROM admin_sessions WHERE expires_at <= ?", (now,))
            session = db.execute(
                "SELECT csrf_digest FROM admin_sessions WHERE token_digest=? AND expires_at>?",
                (digest, now),
            ).fetchone()
        if session is None:
            abort(401)
        if request.method not in {"GET", "HEAD", "OPTIONS"}:
            if request.headers.get("Origin") != public_origin:
                abort(403)
            csrf = request.headers.get("X-CSRF-Token", "")
            if not re.fullmatch(r"[A-Za-z0-9_-]{43}", csrf) or not hmac.compare_digest(
                hashlib.sha256(csrf.encode()).hexdigest(), session["csrf_digest"]
            ):
                abort(403)
        return

    header = request.headers.get("Authorization", "")
    token = header[len("Bearer "):] if header.startswith("Bearer ") else ""
    # The dashboard shell serves static code. Its data and mutations require
    # a verified account with an admin claim on every call.
    if request.endpoint in {
        "dashboard", "dashboard_asset", "dashboard_config", "app_settings",
    }:
        return
    if not token or len(token) > 4096:
        abort(401)
    try:
        g.identity = auth.verify_id_token(token, check_revoked=True)
    except auth.CertificateFetchError:
        abort(503)
    except (ValueError, auth.InvalidIdTokenError, auth.UserDisabledError):
        abort(401)
    # MJ owns subscription records by normalized email. Firebase only proves
    # the signed-in identity; no Firebase UID lookup is used as a subscription key.
    email = g.identity.get("email")
    if not isinstance(email, str) or not email.strip():
        abort(401)
    email = email.strip().lower()
    supplied_email = request.headers.get("X-MJ-Email")
    if supplied_email is not None and supplied_email.strip().lower() != email:
        abort(403)
    g.identity["email"] = email
    g.identity["uid"] = email
    if request.path.startswith("/mj-fasel/admin/") and not (
        g.identity.get("mj_fasel_admin") is True and g.identity.get("email_verified") is True
    ):
        abort(403)
    origin = request.headers.get("Origin")
    if origin is not None and origin != public_origin:
        abort(403)
    if request.endpoint == "devices":
        # An authenticated Firebase account may inspect its own registered
        # devices even before this installation has claimed a device session.
        g.device_id = request.headers.get("X-MJ-Device-ID", "")
        g.session_token = request.headers.get("X-MJ-Session", "")
    elif request.endpoint in {
        "status", "redeem", "stop_session", "stream_lease",
    }:
        g.device_id = request.headers.get("X-MJ-Device-ID", "")
        g.session_token = request.headers.get("X-MJ-Session", "")
        if not g.device_id or not g.session_token:
            abort(401)


def session_valid(db):
    if not valid_device(g.device_id) or not re.fullmatch(r"[A-Za-z0-9_-]{43}", g.session_token):
        return False
    row = db.execute("""SELECT device_id, token_digest FROM registered_devices
                       WHERE uid = ? AND device_id = ?""",
                     (g.identity["uid"], g.device_id)).fetchone()
    digest = hmac.digest(digest_key, g.session_token.encode(), "sha256").hex()
    return (row is not None and hmac.compare_digest(row["device_id"], g.device_id)
            and hmac.compare_digest(row["token_digest"], digest))


def valid_device(value):
    if not isinstance(value, str) or len(value) != 36:
        return False
    try:
        parsed = UUID(value)
        return str(parsed) == value and parsed.version == 4
    except ValueError:
        return False


def device_label(value):
    return (isinstance(value, str) and len(value) <= 80 and
            all(char.isprintable() and char not in "<>" for char in value))


@app.after_request
def security_headers(response):
    response.headers["Cache-Control"] = "no-store"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; script-src 'self' https://www.gstatic.com; "
        "connect-src 'self' https://identitytoolkit.googleapis.com "
        "https://securetoken.googleapis.com https://www.googleapis.com; "
        f"frame-src https://{auth_domain}; "
        "frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
    )
    return response


def subscription(row, now, trial=False):
    if row is None:
        return {"status": "required", "serverTime": now.isoformat()}
    expiration = datetime.fromisoformat(row["ends_at"])
    return {
        "status": "active" if expiration > now else "expired",
        "serverTime": now.isoformat(), "expiresAt": expiration.isoformat(),
        "trial": bool(trial),
    }


def subscription_for_user(db, uid, now):
    row = db.execute("SELECT ends_at, code_digest FROM subscribers WHERE uid=?", (uid,)).fetchone()
    if row is None or row["code_digest"] is None:
        return subscription(row, now, False)
    code = db.execute("SELECT encrypted, days FROM license_codes WHERE digest=?",
                      (row["code_digest"],)).fetchone()
    if code is None:
        return subscription(row, now, False)
    try:
        value = cipher.decrypt(code["encrypted"].encode()).decode()
    except Exception:
        value = ""
    return subscription(row, now,
                        value.startswith(("MJ-TRAIL-", "MJTV-TRAIL-")) or
                        (isinstance(code["days"], int) and code["days"] <= 3))


def safe_device_list(db, uid):
    selected = db.execute("SELECT device_id FROM streaming_devices WHERE uid = ?", (uid,)).fetchone()
    selected_id = selected["device_id"] if selected else None
    rows = db.execute("""SELECT device_id, platform, device_name, created_at, last_seen
                        FROM registered_devices WHERE uid = ?
                        ORDER BY created_at, device_id""", (uid,)).fetchall()
    return [{
        "deviceId": row["device_id"], "platform": row["platform"],
        "deviceName": row["device_name"], "createdAt": row["created_at"],
        "lastSeen": row["last_seen"], "streamingAllowed": row["device_id"] == selected_id,
    } for row in rows]


def ensure_streaming_device(db, uid):
    selected = db.execute("SELECT device_id FROM streaming_devices WHERE uid=?", (uid,)).fetchone()
    if selected is not None:
        return
    first = db.execute("""SELECT device_id FROM registered_devices WHERE uid=?
                         ORDER BY created_at, device_id LIMIT 1""", (uid,)).fetchone()
    if first is not None:
        db.execute("INSERT INTO streaming_devices(uid, device_id) VALUES (?, ?)",
                   (uid, first["device_id"]))


@app.post("/mj-fasel/session")
def start_session():
    """Enroll or refresh one of at most three per-user device sessions."""
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        abort(400)
    if "code" in data:
        return {"status": "invalid_code"}, 422
    supplied_email = data.get("email")
    if supplied_email is not None and (
        not isinstance(supplied_email, str)
        or supplied_email.strip().lower() != g.identity["email"]
    ):
        abort(403)
    device_id = data.get("deviceId")
    platform = data.get("platform", "other")
    device_name = data.get("deviceName", "")
    replace_device_id = data.get("replaceDeviceId")
    if (not valid_device(device_id) or
            not isinstance(platform, str) or
            platform not in {"ios", "android", "web", "macos", "windows", "linux", "other"} or
            not device_label(device_name) or
            (replace_device_id is not None and not valid_device(replace_device_id))):
        abort(400)
    uid = g.identity["uid"]
    secret = secrets.token_urlsafe(32)
    digest = hmac.digest(digest_key, secret.encode(), "sha256").hex()
    now = datetime.now(UTC)
    now_text = now.isoformat()
    with store(write=True) as db:
        existing = db.execute("SELECT 1 FROM registered_devices WHERE uid=? AND device_id=?",
                              (uid, device_id)).fetchone()
        if existing is None:
            count = db.execute("SELECT count(*) FROM registered_devices WHERE uid=?", (uid,)).fetchone()[0]
            if replace_device_id is not None:
                replaced = db.execute(
                    "SELECT 1 FROM registered_devices WHERE uid=? AND device_id=?",
                    (uid, replace_device_id),
                ).fetchone()
                if replaced is None:
                    return {"status": "device_not_found", "devices": safe_device_list(db, uid)}, 404
                lease = db.execute(
                    "SELECT device_id, expires_at FROM stream_leases WHERE uid=?", (uid,)
                ).fetchone()
                if lease is not None and datetime.fromisoformat(lease["expires_at"]) > now:
                    if lease["device_id"] == replace_device_id:
                        return {"status": "stream_in_use", "expiresAt": lease["expires_at"]}, 409
                elif lease is not None:
                    db.execute("DELETE FROM stream_leases WHERE uid=?", (uid,))
                db.execute("DELETE FROM registered_devices WHERE uid=? AND device_id=?",
                           (uid, replace_device_id))
            elif count >= 3:
                return {"status": "device_limit", "devices": safe_device_list(db, uid)}, 409

            db.execute("""INSERT INTO registered_devices
                       (uid, device_id, platform, device_name, token_digest, created_at, last_seen)
                       VALUES (?, ?, ?, ?, ?, ?, ?)""",
                       (uid, device_id, platform, device_name, digest, now_text, now_text))
            selected = db.execute("SELECT device_id FROM streaming_devices WHERE uid=?", (uid,)).fetchone()
            if selected is None:
                db.execute("INSERT INTO streaming_devices(uid, device_id) VALUES (?, ?)",
                           (uid, device_id))
            elif selected["device_id"] == replace_device_id:
                db.execute("UPDATE streaming_devices SET device_id=? WHERE uid=?", (device_id, uid))
        else:
            db.execute("""UPDATE registered_devices SET platform=?, device_name=?,
                       token_digest=?, last_seen=? WHERE uid=? AND device_id=?""",
                       (platform, device_name, digest, now_text, uid, device_id))
        current_subscription = subscription_for_user(db, uid, now)
    return {"sessionToken": secret, "otherDeviceSignedOut": False,
            "subscription": current_subscription}


@app.delete("/mj-fasel/session")
def stop_session():
    with store(write=True) as db:
        if not session_valid(db):
            return {"status": "other_device"}, 409
        db.execute("DELETE FROM registered_devices WHERE uid=? AND device_id=?",
                   (g.identity["uid"], g.device_id))
        ensure_streaming_device(db, g.identity["uid"])
    return "", 204


@app.get("/mj-fasel/devices")
def devices():
    uid = g.identity["uid"]
    with store(write=True) as db:
        has_session_headers = bool(g.device_id or g.session_token)
        if has_session_headers and not session_valid(db):
            return {"status": "other_device"}, 409
        if has_session_headers:
            now_text = datetime.now(UTC).isoformat()
            db.execute("UPDATE registered_devices SET last_seen=? WHERE uid=? AND device_id=?",
                       (now_text, uid, g.device_id))
        selected = db.execute("SELECT device_id FROM streaming_devices WHERE uid=?", (uid,)).fetchone()
        return {
            "devices": safe_device_list(db, uid),
            "streamingDeviceId": selected["device_id"] if selected is not None else None,
        }


@app.put("/mj-fasel/devices/streaming-device")
def set_streaming_device():
    data = request.get_json(silent=True)
    device_id = data.get("deviceId") if isinstance(data, dict) else None
    if not valid_device(device_id):
        return {"status": "invalid_device"}, 400
    uid = g.identity["uid"]
    with store(write=True) as db:
        owned = db.execute("SELECT 1 FROM registered_devices WHERE uid=? AND device_id=?",
                           (uid, device_id)).fetchone()
        if owned is None:
            return {"status": "device_not_found"}, 404
        current = db.execute("SELECT device_id FROM streaming_devices WHERE uid=?", (uid,)).fetchone()
        if current is None or current["device_id"] != device_id:
            now = datetime.now(UTC)
            lease = db.execute(
                "SELECT device_id, expires_at FROM stream_leases WHERE uid=?", (uid,)
            ).fetchone()
            if lease is not None and datetime.fromisoformat(lease["expires_at"]) > now:
                return {"status": "stream_in_use", "expiresAt": lease["expires_at"]}, 409
            if lease is not None:
                db.execute("DELETE FROM stream_leases WHERE uid=?", (uid,))
            db.execute("""INSERT INTO streaming_devices(uid, device_id) VALUES (?, ?)
                       ON CONFLICT(uid) DO UPDATE SET device_id=excluded.device_id""",
                       (uid, device_id))
        return {"status": "ok", "streamingDeviceId": device_id,
                "devices": safe_device_list(db, uid)}


@app.delete("/mj-fasel/devices/<device_id>")
def remove_device(device_id):
    if not valid_device(device_id):
        return {"status": "invalid_device"}, 400
    uid = g.identity["uid"]
    with store(write=True) as db:
        owned = db.execute("SELECT 1 FROM registered_devices WHERE uid=? AND device_id=?",
                           (uid, device_id)).fetchone()
        if owned is None:
            return {"status": "device_not_found"}, 404
        lease = db.execute(
            "SELECT device_id, expires_at FROM stream_leases WHERE uid=?", (uid,)
        ).fetchone()
        now = datetime.now(UTC)
        if lease is not None and datetime.fromisoformat(lease["expires_at"]) > now:
            if lease["device_id"] == device_id:
                return {"status": "stream_in_use", "expiresAt": lease["expires_at"]}, 409
        elif lease is not None:
            db.execute("DELETE FROM stream_leases WHERE uid=?", (uid,))
        db.execute("DELETE FROM registered_devices WHERE uid=? AND device_id=?",
                   (uid, device_id))
        ensure_streaming_device(db, uid)
        return {"status": "ok", "devices": safe_device_list(db, uid)}


STREAM_LEASE_TTL_SECONDS = 90


def valid_lease_id(value):
    if not isinstance(value, str) or len(value) != 36:
        return False
    try:
        parsed = UUID(value)
        return str(parsed) == value and parsed.version == 4
    except ValueError:
        return False


def stream_access_status(db, uid, device_id, now):
    selected = db.execute("SELECT device_id FROM streaming_devices WHERE uid=?", (uid,)).fetchone()
    if selected is None or selected["device_id"] != device_id:
        return "device_not_allowed"
    row = db.execute("SELECT ends_at FROM subscribers WHERE uid=?", (uid,)).fetchone()
    if row is None:
        return "subscription_required"
    if datetime.fromisoformat(row["ends_at"]) <= now:
        return "subscription_expired"
    return None


def lease_data(lease_id, expires_at):
    return {"status": "active", "leaseId": lease_id,
            "expiresAt": expires_at, "ttlSeconds": STREAM_LEASE_TTL_SECONDS}


@app.route("/mj-fasel/stream/lease", methods=["POST", "PUT", "DELETE"])
def stream_lease():
    data = request.get_json(silent=True)
    lease_id = data.get("leaseId") if isinstance(data, dict) else None
    if not valid_lease_id(lease_id):
        return {"status": "invalid_lease_id"}, 400
    uid, device_id = g.identity["uid"], g.device_id
    now = datetime.now(UTC)
    now_text = now.isoformat()
    with store(write=True) as db:
        if not session_valid(db):
            return {"status": "other_device"}, 409
        if request.method != "DELETE":
            denied = stream_access_status(db, uid, device_id, now)
            if denied == "device_not_allowed":
                return {"status": denied}, 403
            if denied is not None:
                return {"status": denied}, 403

        current = db.execute("SELECT device_id, lease_id, expires_at FROM stream_leases WHERE uid=?",
                             (uid,)).fetchone()
        if request.method == "POST":
            if current is not None and datetime.fromisoformat(current["expires_at"]) > now:
                if current["device_id"] == device_id and current["lease_id"] == lease_id:
                    return lease_data(lease_id, current["expires_at"])
                return {"status": "stream_in_use", "expiresAt": current["expires_at"]}, 409
            if current is not None:
                db.execute("DELETE FROM stream_leases WHERE uid=?", (uid,))
            expires_at = (now + timedelta(seconds=STREAM_LEASE_TTL_SECONDS)).isoformat()
            db.execute("INSERT INTO stream_leases(uid, device_id, lease_id, expires_at, created_at) "
                       "VALUES (?, ?, ?, ?, ?)", (uid, device_id, lease_id, expires_at, now_text))
            return lease_data(lease_id, expires_at)

        if current is None or current["device_id"] != device_id or current["lease_id"] != lease_id:
            return {"status": "lease_not_found"}, 409
        if request.method == "PUT":
            if datetime.fromisoformat(current["expires_at"]) <= now:
                db.execute("DELETE FROM stream_leases WHERE uid=? AND lease_id=?", (uid, lease_id))
                return {"status": "lease_expired"}, 409
            expires_at = (now + timedelta(seconds=STREAM_LEASE_TTL_SECONDS)).isoformat()
            db.execute("UPDATE stream_leases SET expires_at=? WHERE uid=? AND lease_id=?",
                       (expires_at, uid, lease_id))
            return lease_data(lease_id, expires_at)

        db.execute("DELETE FROM stream_leases WHERE uid=? AND device_id=? AND lease_id=?",
                   (uid, device_id, lease_id))
        return {"status": "released"}


@app.get("/mj-fasel/subscription")
def status():
    with store() as db:
        if not session_valid(db):
            return {"status": "other_device"}, 409
        current_subscription = subscription_for_user(
            db, g.identity["uid"], datetime.now(UTC)
        )
    return current_subscription


@app.post("/mj-fasel/subscription/redeem")
def redeem():
    data = request.get_json(silent=True)
    code = data.get("code") if isinstance(data, dict) else None
    if not isinstance(code, str) or not LICENSE_CODE_RE.fullmatch(
        code.strip().upper()
    ):
        return {"status": "invalid_code"}, 422
    uid, email = g.identity["uid"], g.identity.get("email")
    if not isinstance(email, str) or not email:
        abort(403)
    digest = hmac.digest(digest_key, code.strip().upper().encode(), "sha256").hex()
    with store(write=True) as db:
        if not session_valid(db):
            return {"status": "other_device"}, 409
        now = datetime.now(UTC)
        cutoff = int(now.timestamp()) - 300
        db.execute("DELETE FROM attempts WHERE timestamp < ?", (cutoff,))
        attempts = db.execute("SELECT count(*) FROM attempts WHERE uid = ?", (uid,)).fetchone()[0]
        if attempts >= 8:
            return {"status": "rate_limited"}, 429
        db.execute("INSERT INTO attempts VALUES (?, ?)", (uid, int(now.timestamp())))
        entry = db.execute("SELECT * FROM license_codes WHERE digest = ?", (digest,)).fetchone()
        row = db.execute("SELECT ends_at FROM subscribers WHERE uid = ?", (uid,)).fetchone()
        if entry is None or (entry["used_by"] is not None and entry["used_by"] != uid):
            return {"status": "invalid_code"}, 422
        if entry["used_by"] == uid:
            if row is None:
                return {"status": "invalid_code"}, 422
            return subscription_for_user(db, uid, now)
        ends_at = extend(db, uid, email, row, now, digest, entry)
        device = db.execute("SELECT device_id, platform, device_name FROM registered_devices "
                            "WHERE uid = ? AND device_id = ?", (uid, g.device_id)).fetchone()
        db.execute("""UPDATE license_codes SET used_by = ?, used_at = ?,
                   device_id = ?, device_platform = ?, device_name = ? WHERE digest = ?""",
                   (uid, now.isoformat(), device["device_id"], device["platform"],
                    device["device_name"], digest))
        return subscription_for_user(db, uid, now)


@app.delete("/mj-fasel/account")
def delete_account():
    """Delete the authenticated user's MJ subscription and device footprint."""
    auth_time = g.identity.get("auth_time")
    now = int(datetime.now(UTC).timestamp())
    if (
        type(auth_time) is not int
        or auth_time > now + 60
        or now - auth_time > 300
    ):
        return {"status": "reauth_required"}, 401

    uid = g.identity["uid"]
    with store(write=True) as db:
        db.execute("DELETE FROM subscribers WHERE uid = ?", (uid,))
        db.execute("DELETE FROM stream_leases WHERE uid = ?", (uid,))
        db.execute("DELETE FROM streaming_devices WHERE uid = ?", (uid,))
        db.execute("DELETE FROM registered_devices WHERE uid = ?", (uid,))
        db.execute("DELETE FROM device_sessions WHERE uid = ?", (uid,))
        db.execute("DELETE FROM attempts WHERE uid = ?", (uid,))
    return {"status": "deleted"}


def extend(db, uid, email, previous, now, digest, code_row=None, *, force_month=False):
    start = max(now, datetime.fromisoformat(previous["ends_at"])) if previous else now
    code = (
        cipher.decrypt(code_row["encrypted"].encode()).decode()
        if code_row is not None and not force_month
        else ""
    )
    if code.startswith(("MJ-", "MJTV-")):
        days = code_row["days"]
        if not isinstance(days, int) or days < 1:
            days = 3 if code.startswith(("MJ-TRAIL-", "MJTV-TRAIL-")) else 30
        ends_at = (start + timedelta(days=days)).isoformat()
    else:
        ends_at = next_month(start).isoformat()
    db.execute("""
        INSERT INTO subscribers VALUES (?, ?, ?, ?)
        ON CONFLICT(uid) DO UPDATE
        SET email = excluded.email, code_digest = excluded.code_digest, ends_at = excluded.ends_at
    """, (uid, email, digest, ends_at))
    return ends_at


@app.get("/mj-fasel/settings")
def app_settings():
    with store() as db:
        rows = db.execute("SELECT key, value FROM app_settings").fetchall()
    values = {row["key"]: row["value"] for row in rows}
    return {
        "localMode": values.get("local_mode") == "1",
        "localModeMessage": values.get("local_mode_message", ""),
        "accountSyncEnabled": values.get("account_sync_enabled", "1") == "1",
        "userMessage": values.get("user_message", ""),
    }


@app.post("/mj-fasel/admin/login")
def admin_login():
    if request.headers.get("Origin") != public_origin:
        abort(403)
    data = request.get_json(silent=True)
    username = data.get("username") if isinstance(data, dict) else None
    password = data.get("password") if isinstance(data, dict) else None
    now = int(datetime.now(UTC).timestamp())
    with store(write=True) as db:
        db.execute("DELETE FROM admin_login_attempts WHERE timestamp < ?",
                   (now - ADMIN_LOGIN_WINDOW_SECONDS,))
        attempts = db.execute("SELECT count(*) FROM admin_login_attempts").fetchone()[0]
        if attempts >= ADMIN_LOGIN_MAX_ATTEMPTS:
            return {"status": "login_failed"}, 429
        db.execute("INSERT INTO admin_login_attempts(timestamp) VALUES (?)", (now,))
    valid_user = isinstance(username, str) and hmac.compare_digest(username, admin_user)
    valid_password = isinstance(password, str) and hmac.compare_digest(password, admin_password)
    if not (valid_user and valid_password):
        return {"status": "login_failed"}, 401
    token, csrf = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
    expires = now + ADMIN_SESSION_SECONDS
    with store(write=True) as db:
        db.execute("INSERT INTO admin_sessions VALUES (?, ?, ?, ?)",
                   (hashlib.sha256(token.encode()).hexdigest(),
                    hashlib.sha256(csrf.encode()).hexdigest(), now, expires))
        db.execute("DELETE FROM admin_login_attempts")
    response = make_response({"status": "ok", "csrfToken": csrf})
    response.set_cookie("mj_fasel_admin", token, max_age=ADMIN_SESSION_SECONDS,
                        secure=True, httponly=True, samesite="Strict", path="/mj-fasel/admin/")
    response.set_cookie("mj_fasel_csrf", csrf, max_age=ADMIN_SESSION_SECONDS,
                        secure=True, httponly=False, samesite="Strict", path="/mj-fasel/admin/")
    return response


@app.get("/mj-fasel/admin/session")
def admin_session():
    csrf = request.cookies.get("mj_fasel_csrf", "")
    raw = request.cookies.get("mj_fasel_admin", "")
    digest = hashlib.sha256(raw.encode()).hexdigest()
    now = int(datetime.now(UTC).timestamp())
    with store() as db:
        row = db.execute("SELECT csrf_digest FROM admin_sessions WHERE token_digest=? AND expires_at>?",
                         (digest, now)).fetchone()
    if row is None or not re.fullmatch(r"[A-Za-z0-9_-]{43}", csrf) or not hmac.compare_digest(
        hashlib.sha256(csrf.encode()).hexdigest(), row["csrf_digest"]
    ):
        abort(401)
    return {"csrfToken": csrf}


@app.post("/mj-fasel/admin/logout")
def admin_logout():
    raw = request.cookies.get("mj_fasel_admin", "")
    with store(write=True) as db:
        db.execute("DELETE FROM admin_sessions WHERE token_digest=?",
                   (hashlib.sha256(raw.encode()).hexdigest(),))
    response = make_response({"status": "ok"})
    response.delete_cookie("mj_fasel_admin", path="/mj-fasel/admin/", secure=True,
                           httponly=True, samesite="Strict")
    response.delete_cookie("mj_fasel_csrf", path="/mj-fasel/admin/", secure=True,
                           samesite="Strict")
    return response


@app.post("/mj-fasel/admin/settings")
def update_app_settings():
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        abort(400)
    values = {
        "local_mode": "1" if data.get("localMode") is True else "0",
        "account_sync_enabled": "1" if data.get("accountSyncEnabled", True) is True else "0",
        "local_mode_message": data.get("localModeMessage", ""),
        "user_message": data.get("userMessage", ""),
    }
    for key in ("local_mode_message", "user_message"):
        value = values[key]
        if (not isinstance(value, str) or len(value) > 500 or
                "<" in value or ">" in value):
            return {"status": "invalid_message"}, 400
    with store(write=True) as db:
        db.executemany(
            "INSERT INTO app_settings(key, value) VALUES (?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            values.items(),
        )
    return {"status": "ok"}


@app.get("/mj-fasel/admin/dashboard")
def dashboard():

    return send_from_directory(Path(__file__).parent / "dashboard", "index.html")


@app.get("/mj-fasel/admin/dashboard/<any(dashboard.js,dashboard.css):asset>")
def dashboard_asset(asset):
    return send_from_directory(Path(__file__).parent / "dashboard", asset)


@app.get("/mj-fasel/admin/subscribers")
def subscribers():
    now = datetime.now(UTC)
    with store() as db:
        rows = db.execute("""
            SELECT s.uid, s.email, s.ends_at, c.encrypted,
                   c.device_id AS redeemed_device_id,
                   d.device_id, d.platform, d.device_name,
                   (SELECT count(*) FROM registered_devices r WHERE r.uid=s.uid) AS device_count,
                   EXISTS(SELECT 1 FROM stream_leases l
                          WHERE l.uid=s.uid AND l.expires_at > ?) AS stream_active
            FROM subscribers s LEFT JOIN license_codes c ON s.code_digest = c.digest
            LEFT JOIN streaming_devices sd ON s.uid = sd.uid
            LEFT JOIN registered_devices d ON d.uid = s.uid AND d.device_id = sd.device_id
            ORDER BY s.ends_at
        """, (now.isoformat(),)).fetchall()
    return {
        "serverTime": now.isoformat(),
        "subscribers": [{
        "uid": row["uid"], "email": row["email"], "expiresAt": row["ends_at"],
        "code": cipher.decrypt(row["encrypted"].encode()).decode() if row["encrypted"] else "",
        "deviceId": row["device_id"], "platform": row["platform"],
        "deviceName": row["device_name"], "redeemedDeviceId": row["redeemed_device_id"],
        "deviceCount": row["device_count"], "streamActive": bool(row["stream_active"]),
        } for row in rows],
    }


@app.post("/mj-fasel/admin/subscribers/<uid>/renew")
def renew(uid):
    with store(write=True) as db:
        row = db.execute("SELECT * FROM subscribers WHERE uid = ?", (uid,)).fetchone()
        if row is None:
            abort(404)
        expiry = extend(
            db, uid, row["email"], row, datetime.now(UTC),
            row["code_digest"], force_month=True,
        )
    return {"expiresAt": expiry}


@app.delete("/mj-fasel/admin/subscribers/<uid>")
def delete(uid):
    with store(write=True) as db:
        db.execute("DELETE FROM subscribers WHERE uid = ?", (uid,))
    return "", 204


@app.route("/mj-fasel/admin/codes", methods=["GET", "POST", "DELETE"])
def codes():
    if request.method == "DELETE":
        data = request.get_json(silent=True)
        codes = data.get("codes") if isinstance(data, dict) else None
        if (not isinstance(codes, list) or not 1 <= len(codes) <= 80 or
                any(not isinstance(code, str) for code in codes)):
            abort(400)
        normalized = {code.strip().upper() for code in codes}
        if any(not LICENSE_CODE_RE.fullmatch(code) for code in normalized):
            abort(400)
        deleted = 0
        with store(write=True) as db:
            for code in normalized:
                digest = hmac.digest(digest_key, code.encode(), "sha256").hex()
                result = db.execute(
                    "DELETE FROM license_codes WHERE digest=? AND used_by IS NULL", (digest,)
                )
                deleted += result.rowcount
        return {"deleted": deleted}

    if request.method == "POST":
        data = request.get_json(silent=True)
        count = data.get("count") if isinstance(data, dict) else None
        code_type = data.get("type", "standard") if isinstance(data, dict) else None
        if (type(count) is not int or not 1 <= count <= 200 or
                not isinstance(code_type, str) or code_type not in {"standard", "trial"}):
            abort(400)
        now = datetime.now(UTC).isoformat()
        alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        with store(write=True) as db:
            for _ in range(count):
                while True:
                    if code_type == "trial":
                        code = "MJTV-TRAIL-" + "".join(
                            secrets.choice(alphabet) for _ in range(4)
                        ) + "-" + "".join(secrets.choice(alphabet) for _ in range(5))
                        days = 3
                    else:
                        code = "MJTV-" + "".join(
                            secrets.choice(alphabet) for _ in range(5)
                        ) + "-" + "".join(secrets.choice(alphabet) for _ in range(5))
                        days = 30
                    digest = hmac.digest(digest_key, code.encode(), "sha256").hex()
                    if db.execute("SELECT 1 FROM license_codes WHERE digest=?", (digest,)).fetchone() is None:
                        break
                db.execute("""INSERT INTO license_codes (digest, encrypted, created_at, days)
                           VALUES (?, ?, ?, ?)""",
                           (digest, cipher.encrypt(code.encode()).decode(), now, days))
    with store() as db:
        rows = db.execute("""SELECT encrypted FROM license_codes WHERE used_by IS NULL
                           ORDER BY created_at DESC""").fetchall()
    return jsonify([{
        "code": cipher.decrypt(row["encrypted"].encode()).decode(), "usedAt": None,
    } for row in rows])
