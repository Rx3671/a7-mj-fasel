import calendar
from contextlib import contextmanager
from datetime import UTC, datetime
import hashlib
import hmac
import os
import re
import secrets
import sqlite3
from pathlib import Path

from cryptography.fernet import Fernet
import firebase_admin
from firebase_admin import auth
from flask import Flask, abort, g, jsonify, request, send_from_directory

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 4096
firebase_admin.initialize_app(options={"projectId": os.environ["FIREBASE_PROJECT_ID"]})
key = os.environ["MJ_FASEL_CODE_KEY"].encode()
cipher = Fernet(key)
digest_key = hmac.digest(key, b"mj-fasel-v1", hashlib.sha256)
database = os.environ["MJ_FASEL_DB"]
public_origin = os.environ["MJ_FASEL_ORIGIN"].rstrip("/")
auth_domain = os.environ["FIREBASE_AUTH_DOMAIN"]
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


with store() as db:
    db.executescript("""
        PRAGMA journal_mode = WAL;
        CREATE TABLE IF NOT EXISTS license_codes (
            digest TEXT PRIMARY KEY, encrypted TEXT NOT NULL,
            created_at TEXT NOT NULL, used_by TEXT, used_at TEXT
        );
        CREATE TABLE IF NOT EXISTS subscribers (
            uid TEXT PRIMARY KEY, email TEXT NOT NULL,
            code_digest TEXT REFERENCES license_codes(digest), ends_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS attempts (
            uid TEXT NOT NULL, timestamp INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS attempts_by_user ON attempts(uid, timestamp);
    """)


@app.before_request
def authorize():
    header = request.headers.get("Authorization", "")
    token = header.removeprefix("Bearer ") if header.startswith("Bearer ") else ""
    # The dashboard shell serves static code. Its data and mutations require
    # a verified account with an admin claim on every call.
    if request.endpoint in {"dashboard", "dashboard_asset", "dashboard_config"}:
        return
    if not token or len(token) > 4096:
        abort(401)
    try:
        g.identity = auth.verify_id_token(token, check_revoked=True)
    except auth.CertificateFetchError:
        abort(503)
    except (ValueError, auth.InvalidIdTokenError, auth.UserDisabledError):
        abort(401)
    if request.path.startswith("/mj-fasel/admin/") and not (
        g.identity.get("mj_fasel_admin") is True and g.identity.get("email_verified") is True
    ):
        abort(403)
    origin = request.headers.get("Origin")
    if origin is not None and origin != public_origin:
        abort(403)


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


def subscription(row, now):
    if row is None:
        return {"status": "required", "serverTime": now.isoformat()}
    expiration = datetime.fromisoformat(row["ends_at"])
    return {
        "status": "active" if expiration > now else "expired",
        "serverTime": now.isoformat(), "expiresAt": expiration.isoformat(),
    }


@app.get("/mj-fasel/subscription")
def status():
    with store() as db:
        row = db.execute("SELECT ends_at FROM subscribers WHERE uid = ?",
                         (g.identity["uid"],)).fetchone()
    return subscription(row, datetime.now(UTC))


@app.post("/mj-fasel/subscription/redeem")
def redeem():
    data = request.get_json(silent=True)
    code = data.get("code") if isinstance(data, dict) else None
    if not isinstance(code, str) or not re.fullmatch(r"MF-[0-9A-F]{32}", code.strip().upper()):
        return {"status": "invalid_code"}, 422
    uid, email = g.identity["uid"], g.identity.get("email")
    if not isinstance(email, str) or not email:
        abort(403)
    digest = hmac.digest(digest_key, code.strip().upper().encode(), "sha256").hex()
    with store(write=True) as db:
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
            return subscription(row, now)
        ends_at = extend(db, uid, email, row, now, digest)
        db.execute("UPDATE license_codes SET used_by = ?, used_at = ? WHERE digest = ?",
                   (uid, now.isoformat(), digest))
        return subscription({"ends_at": ends_at}, now)


def extend(db, uid, email, previous, now, digest):
    start = max(now, datetime.fromisoformat(previous["ends_at"])) if previous else now
    ends_at = next_month(start).isoformat()
    db.execute("""
        INSERT INTO subscribers VALUES (?, ?, ?, ?)
        ON CONFLICT(uid) DO UPDATE
        SET email = excluded.email, code_digest = excluded.code_digest, ends_at = excluded.ends_at
    """, (uid, email, digest, ends_at))
    return ends_at


@app.get("/mj-fasel/admin/dashboard")
def dashboard():
    return send_from_directory(Path(__file__).parent / "dashboard", "index.html")


@app.get("/mj-fasel/admin/dashboard/<any(dashboard.js,dashboard.css):asset>")
def dashboard_asset(asset):
    return send_from_directory(Path(__file__).parent / "dashboard", asset)


@app.get("/mj-fasel/admin/config")
def dashboard_config():
    return {
        "apiKey": os.environ["FIREBASE_WEB_API_KEY"],
        "authDomain": auth_domain,
        "appId": os.environ["FIREBASE_WEB_APP_ID"],
        "projectId": os.environ["FIREBASE_PROJECT_ID"],
    }


@app.get("/mj-fasel/admin/subscribers")
def subscribers():
    with store() as db:
        rows = db.execute("""
            SELECT s.uid, s.email, s.ends_at, c.encrypted
            FROM subscribers s LEFT JOIN license_codes c ON s.code_digest = c.digest
            ORDER BY s.ends_at
        """).fetchall()
    return {
        "serverTime": datetime.now(UTC).isoformat(),
        "subscribers": [{
        "uid": row["uid"], "email": row["email"], "expiresAt": row["ends_at"],
        "code": cipher.decrypt(row["encrypted"].encode()).decode() if row["encrypted"] else "",
        } for row in rows],
    }


@app.post("/mj-fasel/admin/subscribers/<uid>/renew")
def renew(uid):
    with store(write=True) as db:
        row = db.execute("SELECT * FROM subscribers WHERE uid = ?", (uid,)).fetchone()
        if row is None:
            abort(404)
        expiry = extend(db, uid, row["email"], row, datetime.now(UTC), row["code_digest"])
    return {"expiresAt": expiry}


@app.delete("/mj-fasel/admin/subscribers/<uid>")
def delete(uid):
    with store(write=True) as db:
        db.execute("DELETE FROM subscribers WHERE uid = ?", (uid,))
    return "", 204


@app.route("/mj-fasel/admin/codes", methods=["GET", "POST"])
def codes():
    if request.method == "POST":
        data = request.get_json(silent=True)
        count = data.get("count") if isinstance(data, dict) else None
        if type(count) is not int or not 1 <= count <= 200:
            abort(400)
        now = datetime.now(UTC).isoformat()
        with store(write=True) as db:
            for _ in range(count):
                code = f"MF-{secrets.token_hex(16).upper()}"
                digest = hmac.digest(digest_key, code.encode(), "sha256").hex()
                db.execute("INSERT INTO license_codes VALUES (?, ?, ?, NULL, NULL)",
                           (digest, cipher.encrypt(code.encode()).decode(), now))
    with store() as db:
        rows = db.execute("SELECT encrypted, used_at FROM license_codes ORDER BY created_at DESC").fetchall()
    return jsonify([{
        "code": cipher.decrypt(row["encrypted"].encode()).decode(), "usedAt": row["used_at"],
    } for row in rows])
