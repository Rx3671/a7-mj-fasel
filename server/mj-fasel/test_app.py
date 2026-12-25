"""Isolated protocol tests; Firebase Admin token verification is replaced by a fake."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import UTC, datetime
import importlib.util
import hmac
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import types
import unittest
from unittest.mock import patch
from uuid import uuid4

from cryptography.fernet import Fernet


SOURCE = Path(__file__).with_name("app.py")


class SubscriptionServerTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.db = str(Path(self.temp.name) / "subscriptions.sqlite3")
        auth = types.ModuleType("firebase_admin.auth")
        auth.CertificateFetchError = type("CertificateFetchError", (Exception,), {})
        auth.InvalidIdTokenError = type("InvalidIdTokenError", (Exception,), {})
        auth.UserDisabledError = type("UserDisabledError", (Exception,), {})
        auth.verify_id_token = lambda token, check_revoked: {
            "uid": token, "email": f"{token}@example.test",
            "mj_fasel_admin": token == "admin", "email_verified": True,
        }
        admin = types.ModuleType("firebase_admin")
        admin.auth = auth
        admin.initialize_app = lambda **kwargs: None
        self.modules = patch.dict(sys.modules, {"firebase_admin": admin,
                                               "firebase_admin.auth": auth})
        self.modules.start()
        self.env = patch.dict(os.environ, {
            "MJ_FASEL_CODE_KEY": Fernet.generate_key().decode(),
            "MJ_FASEL_DB": self.db,
            "MJ_FASEL_ORIGIN": "https://example.test",
            "FIREBASE_PROJECT_ID": "test-project",
            "FIREBASE_AUTH_DOMAIN": "test-project.firebaseapp.com",
            "FIREBASE_WEB_API_KEY": "test-public-key",
            "FIREBASE_WEB_APP_ID": "test-public-id",
        })
        self.env.start()
        spec = importlib.util.spec_from_file_location("mj_fasel_test_service", SOURCE)
        self.service = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.service)
        self.client = self.service.app.test_client()
        self.devices = {}

    def tearDown(self):
        self.env.stop()
        self.modules.stop()
        self.temp.cleanup()

    @staticmethod
    def headers(uid, device=None):
        result = {"Authorization": f"Bearer {uid}"}
        if device:
            result.update({"X-MJ-Device-ID": device[0], "X-MJ-Session": device[1]})
        return result

    def session_request(self, uid, device_id=None, replace_device_id=None, platform="ios"):
        device_id = device_id or str(uuid4())
        body = {"deviceId": device_id, "platform": platform, "deviceName": "Test device"}
        if replace_device_id is not None:
            body["replaceDeviceId"] = replace_device_id
        return device_id, self.client.post("/mj-fasel/session", headers=self.headers(uid), json=body)

    def login(self, uid, device_id=None, replace_device_id=None, platform="ios"):
        device_id, response = self.session_request(uid, device_id, replace_device_id, platform)
        self.assertEqual(response.status_code, 200)
        return (device_id, response.json["sessionToken"]), response.json

    def make_codes(self, count=1):
        response = self.client.post("/mj-fasel/admin/codes",
                                    headers=self.headers("admin"), json={"count": count})
        self.assertEqual(response.status_code, 200)
        return [item["code"] for item in response.json]

    def activate(self, uid, device):
        code = self.make_codes()[0]
        response = self.client.post("/mj-fasel/subscription/redeem",
                                    headers=self.headers(uid, device), json={"code": code})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json["status"], "active")

    def acquire(self, uid, device, lease_id=None):
        lease_id = lease_id or str(uuid4())
        response = self.client.post("/mj-fasel/stream/lease",
                                    headers=self.headers(uid, device), json={"leaseId": lease_id})
        return lease_id, response

    def test_authentication_and_device_validation(self):
        self.assertEqual(self.client.get("/mj-fasel/subscription").status_code, 401)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user")).status_code, 401)
        self.assertEqual(self.client.get("/mj-fasel/devices").status_code, 401)
        own_devices = self.client.get("/mj-fasel/devices", headers=self.headers("user"))
        self.assertEqual(own_devices.status_code, 200)
        self.assertEqual(own_devices.json["devices"], [])
        self.assertEqual(self.client.post("/mj-fasel/stream/lease",
                                          headers=self.headers("user"),
                                          json={"leaseId": str(uuid4())}).status_code, 401)
        self.assertEqual(self.client.get("/mj-fasel/admin/codes",
                                         headers=self.headers("user")).status_code, 403)
        self.assertEqual(self.client.post("/mj-fasel/session", headers=self.headers("user"),
                                          json={"deviceId": "forged"}).status_code, 400)
        self.assertEqual(self.client.post("/mj-fasel/session", headers=self.headers("user"),
                                          json={"deviceId": str(uuid4()), "platform": []}).status_code, 400)
        self.assertEqual(self.client.post("/mj-fasel/session", headers=self.headers("user"),
                                          json={"deviceId": str(uuid4()), "deviceName": "x" * 81}).status_code, 400)

    def test_legacy_single_device_migration_runs_once_and_selects_first_device(self):
        legacy_db = str(Path(self.temp.name) / "legacy.sqlite3")
        device_id = str(uuid4())
        token_digest = "a" * 64
        with closing(sqlite3.connect(legacy_db)) as db, db:
            db.execute("""CREATE TABLE device_sessions (
                       uid TEXT PRIMARY KEY, device_id TEXT NOT NULL,
                       platform TEXT NOT NULL, device_name TEXT NOT NULL,
                       token_digest TEXT NOT NULL, created_at TEXT NOT NULL)""")
            db.execute("INSERT INTO device_sessions VALUES (?, ?, ?, ?, ?, ?)",
                       ("migrated", device_id, "ios", "Legacy phone", token_digest,
                        "2025-01-01T00:00:00+00:00"))
        with patch.dict(os.environ, {"MJ_FASEL_DB": legacy_db}):
            spec = importlib.util.spec_from_file_location("mj_fasel_legacy_migration", SOURCE)
            migrated = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(migrated)
            with closing(sqlite3.connect(legacy_db)) as db:
                device = db.execute("SELECT device_id, token_digest FROM registered_devices "
                                    "WHERE uid='migrated'").fetchone()
                selected = db.execute("SELECT device_id FROM streaming_devices "
                                      "WHERE uid='migrated'").fetchone()
            self.assertEqual(device, (device_id, token_digest))
            self.assertEqual(selected, (device_id,))
            with closing(sqlite3.connect(legacy_db)) as db, db:
                db.execute("PRAGMA foreign_keys=ON")
                db.execute("DELETE FROM registered_devices WHERE uid='migrated'")
            spec = importlib.util.spec_from_file_location("mj_fasel_legacy_migration_again", SOURCE)
            restarted = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(restarted)
            with closing(sqlite3.connect(legacy_db)) as db:
                resurrected = db.execute("SELECT 1 FROM registered_devices WHERE uid='migrated'").fetchone()
            self.assertIsNone(resurrected)

    def test_redeem_once_records_device_and_removes_available_code(self):
        device, first = self.login("user")
        self.assertEqual(first["subscription"]["status"], "required")
        self.assertFalse(first["otherDeviceSignedOut"])
        code = self.make_codes()[0]
        url = "/mj-fasel/subscription/redeem"
        self.assertEqual(self.client.post(url, headers=self.headers("user"),
                                          json={"code": code}).status_code, 401)
        redemption = self.client.post(url, headers=self.headers("user", device),
                                      json={"code": code})
        self.assertEqual(redemption.status_code, 200)
        self.assertEqual(redemption.json["status"], "active")
        listed = self.client.get("/mj-fasel/admin/codes", headers=self.headers("admin"))
        self.assertNotIn(code, [item["code"] for item in listed.json])
        repeated = self.client.post(url, headers=self.headers("user", device),
                                    json={"code": code})
        self.assertEqual(repeated.json["expiresAt"], redemption.json["expiresAt"])
        with closing(sqlite3.connect(self.db)) as db:
            record = db.execute("SELECT used_by, device_id, device_platform, device_name "
                                "FROM license_codes WHERE used_by = 'user'").fetchone()
        self.assertEqual(record, ("user", device[0], "ios", "Test device"))
        stranger, _ = self.login("stranger")
        self.assertEqual(self.client.post(url, headers=self.headers("stranger", stranger),
                                          json={"code": code}).status_code, 422)

    def test_multiple_devices_keep_independent_sessions_and_logout_is_scoped(self):
        first, _ = self.login("user")
        second, response = self.login("user")
        self.assertFalse(response["otherDeviceSignedOut"])
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", first)).status_code, 200)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", second)).status_code, 200)
        self.assertEqual(self.client.delete("/mj-fasel/session",
                                            headers=self.headers("user", first)).status_code, 204)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", first)).status_code, 409)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", second)).status_code, 200)

    def test_device_limit_returns_safe_list_and_owned_replacement_is_atomic(self):
        sessions = [self.login("user")[0] for _ in range(3)]
        fourth_id = str(uuid4())
        device_id, blocked = self.session_request("user", fourth_id)
        self.assertEqual(device_id, fourth_id)
        self.assertEqual(blocked.status_code, 409)
        self.assertEqual(blocked.json["status"], "device_limit")
        self.assertEqual(len(blocked.json["devices"]), 3)
        self.assertEqual(sum(item["streamingAllowed"] for item in blocked.json["devices"]), 1)
        self.assertNotIn("sessionToken", str(blocked.json))

        replacement, replaced = self.login("user", fourth_id,
                                           replace_device_id=sessions[1][0])
        self.assertFalse(replaced["otherDeviceSignedOut"])
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", sessions[1])).status_code, 409)
        listing = self.client.get("/mj-fasel/devices", headers=self.headers("user", sessions[0]))
        self.assertEqual(listing.status_code, 200)
        self.assertEqual({item["deviceId"] for item in listing.json["devices"]},
                         {sessions[0][0], sessions[2][0], replacement[0]})

    def test_replacement_cannot_remove_another_users_device(self):
        own = [self.login("user")[0] for _ in range(3)]
        foreign, _ = self.login("stranger")
        candidate = str(uuid4())
        device_id, response = self.session_request("user", candidate,
                                                   replace_device_id=foreign[0])
        self.assertEqual(response.status_code, 404)
        self.assertEqual(response.json["status"], "device_not_found")
        listing = self.client.get("/mj-fasel/devices", headers=self.headers("user", own[0]))
        self.assertEqual(len(listing.json["devices"]), 3)
        self.assertNotIn(device_id, {item["deviceId"] for item in listing.json["devices"]})
        self.assertEqual(self.client.get("/mj-fasel/devices",
                                         headers=self.headers("stranger", foreign)).status_code, 200)

    def test_streaming_device_selection_and_owned_removal(self):
        first, _ = self.login("user")
        second, _ = self.login("user")
        self.activate("user", first)
        listing = self.client.get("/mj-fasel/devices", headers=self.headers("user", first))
        self.assertEqual(listing.json["streamingDeviceId"], first[0])
        selected = self.client.put("/mj-fasel/devices/streaming-device",
                                   headers=self.headers("user", first), json={"deviceId": second[0]})
        self.assertEqual(selected.status_code, 200)
        self.assertEqual(selected.json["streamingDeviceId"], second[0])
        admin_subscribers = self.client.get("/mj-fasel/admin/subscribers",
                                            headers=self.headers("admin"))
        self.assertEqual(admin_subscribers.status_code, 200)
        self.assertEqual(admin_subscribers.json["subscribers"][0]["deviceId"], second[0])
        foreign, _ = self.login("stranger")
        forbidden = self.client.put("/mj-fasel/devices/streaming-device",
                                    headers=self.headers("user", first), json={"deviceId": foreign[0]})
        self.assertEqual(forbidden.status_code, 404)
        self.assertEqual(self.client.delete(f"/mj-fasel/devices/{foreign[0]}",
                                            headers=self.headers("user", first)).status_code, 404)
        removed = self.client.delete(f"/mj-fasel/devices/{second[0]}",
                                     headers=self.headers("user", first))
        self.assertEqual(removed.status_code, 200)
        self.assertEqual(removed.json["devices"][0]["deviceId"], first[0])
        self.assertTrue(removed.json["devices"][0]["streamingAllowed"])

    def test_app_settings_remain_publicly_readable_and_admin_only_mutable(self):
        defaults = self.client.get("/mj-fasel/settings")
        self.assertEqual(defaults.status_code, 200)
        self.assertEqual(defaults.json["localMode"], False)
        self.assertEqual(defaults.json["accountSyncEnabled"], True)

        denied = self.client.post("/mj-fasel/admin/settings",
                                  headers=self.headers("user"), json={"localMode": True})
        self.assertEqual(denied.status_code, 403)
        saved = self.client.post("/mj-fasel/admin/settings",
                                 headers=self.headers("admin"),
                                 json={"localMode": True,
                                       "localModeMessage": "تحديث صيانة",
                                       "accountSyncEnabled": False,
                                       "userMessage": "رسالة عامة"})
        self.assertEqual(saved.status_code, 200)
        self.assertEqual(self.client.get("/mj-fasel/settings").json, {
            "localMode": True,
            "localModeMessage": "تحديث صيانة",
            "accountSyncEnabled": False,
            "userMessage": "رسالة عامة",
        })
        invalid = self.client.post("/mj-fasel/admin/settings",
                                   headers=self.headers("admin"),
                                   json={"userMessage": "<script>"})
        self.assertEqual(invalid.status_code, 400)

    def test_authenticated_account_can_manage_devices_without_current_session(self):
        first, _ = self.login("user")
        second, _ = self.login("user")
        headers = self.headers("user")
        listed = self.client.get("/mj-fasel/devices", headers=headers)
        self.assertEqual(listed.status_code, 200)
        self.assertEqual(len(listed.json["devices"]), 2)

        selected = self.client.put("/mj-fasel/devices/streaming-device",
                                   headers=headers, json={"deviceId": second[0]})
        self.assertEqual(selected.status_code, 200)
        self.assertEqual(selected.json["streamingDeviceId"], second[0])
        removed = self.client.delete(f"/mj-fasel/devices/{first[0]}", headers=headers)
        self.assertEqual(removed.status_code, 200)
        self.assertEqual([item["deviceId"] for item in removed.json["devices"]], [second[0]])

    def test_legacy_mj_trial_code_keeps_its_three_day_term(self):
        device, _ = self.login("user")
        code = "MJ-TRAIL-ABCDE"
        digest = hmac.digest(self.service.digest_key, code.encode(), "sha256").hex()
        with self.service.store(write=True) as db:
            db.execute("""INSERT INTO license_codes(digest, encrypted, created_at, days)
                       VALUES (?, ?, ?, ?)""",
                       (digest, self.service.cipher.encrypt(code.encode()).decode(),
                        datetime.now(UTC).isoformat(), 3))
        response = self.client.post("/mj-fasel/subscription/redeem",
                                    headers=self.headers("user", device),
                                    json={"code": code})
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.json["trial"])
        server_time = datetime.fromisoformat(response.json["serverTime"])
        expiry = datetime.fromisoformat(response.json["expiresAt"])
        self.assertEqual((expiry - server_time).days, 3)

    def test_active_lease_prevents_device_selection_removal_and_replacement(self):
        selected, _ = self.login("user")
        alternative, _ = self.login("user")
        self.activate("user", selected)
        lease_id, acquired = self.acquire("user", selected)
        self.assertEqual(acquired.status_code, 200)

        changed = self.client.put("/mj-fasel/devices/streaming-device",
                                  headers=self.headers("user", selected),
                                  json={"deviceId": alternative[0]})
        removed = self.client.delete(f"/mj-fasel/devices/{selected[0]}",
                                     headers=self.headers("user", selected))
        candidate = str(uuid4())
        _, replaced = self.session_request("user", candidate,
                                           replace_device_id=selected[0])
        self.assertEqual(changed.status_code, 409)
        self.assertEqual(removed.status_code, 409)
        self.assertEqual(replaced.status_code, 409)
        self.assertEqual(changed.json["status"], "stream_in_use")
        self.assertEqual(removed.json["status"], "stream_in_use")
        self.assertEqual(replaced.json["status"], "stream_in_use")

        self.assertEqual(self.client.delete(
            "/mj-fasel/stream/lease", headers=self.headers("user", selected),
            json={"leaseId": lease_id}).status_code, 200)
        changed_after_stop = self.client.put(
            "/mj-fasel/devices/streaming-device", headers=self.headers("user", selected),
            json={"deviceId": alternative[0]})
        self.assertEqual(changed_after_stop.status_code, 200)

    def test_lease_acquire_is_exclusive_and_idempotent_under_race(self):
        selected, _ = self.login("user")
        other, _ = self.login("user")
        self.activate("user", selected)
        self.assertEqual(self.client.put("/mj-fasel/devices/streaming-device",
                                         headers=self.headers("user", selected),
                                         json={"deviceId": other[0]}).status_code, 200)

        denied_id, denied = self.acquire("user", selected)
        self.assertEqual(denied.status_code, 403)
        self.assertEqual(denied.json["status"], "device_not_allowed")

        lease_id = str(uuid4())
        first = self.client.post("/mj-fasel/stream/lease", headers=self.headers("user", other),
                                 json={"leaseId": lease_id})
        repeated = self.client.post("/mj-fasel/stream/lease", headers=self.headers("user", other),
                                    json={"leaseId": lease_id})
        self.assertEqual(first.status_code, 200)
        self.assertEqual(first.json["ttlSeconds"], 90)
        self.assertEqual(repeated.status_code, 200)
        self.assertEqual(repeated.json, first.json)

        racer, _ = self.login("racer")
        self.activate("racer", racer)
        ids = [str(uuid4()), str(uuid4())]
        def concurrent_acquire(candidate):
            with self.service.app.test_client() as client:
                return client.post("/mj-fasel/stream/lease", headers=self.headers("racer", racer),
                                   json={"leaseId": candidate}).status_code
        with ThreadPoolExecutor(max_workers=2) as pool:
            statuses = list(pool.map(concurrent_acquire, ids))
        self.assertEqual(statuses.count(200), 1)
        self.assertEqual(statuses.count(409), 1)

    def test_lease_renew_expiry_and_stale_release_cannot_revoke_new_lease(self):
        device, _ = self.login("user")
        self.activate("user", device)
        old_id, acquired = self.acquire("user", device)
        self.assertEqual(acquired.status_code, 200)
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute("UPDATE stream_leases SET expires_at='2000-01-01T00:00:00+00:00' "
                       "WHERE uid='user'")
        expired = self.client.put("/mj-fasel/stream/lease", headers=self.headers("user", device),
                                  json={"leaseId": old_id})
        self.assertEqual(expired.status_code, 409)
        self.assertEqual(expired.json["status"], "lease_expired")

        new_id, renewed = self.acquire("user", device)
        self.assertEqual(renewed.status_code, 200)
        stale_release = self.client.delete("/mj-fasel/stream/lease",
                                           headers=self.headers("user", device),
                                           json={"leaseId": old_id})
        self.assertEqual(stale_release.status_code, 409)
        self.assertEqual(stale_release.json["status"], "lease_not_found")
        heartbeat = self.client.put("/mj-fasel/stream/lease",
                                    headers=self.headers("user", device),
                                    json={"leaseId": new_id})
        self.assertEqual(heartbeat.status_code, 200)
        self.assertGreater(heartbeat.json["expiresAt"], renewed.json["expiresAt"])
        released = self.client.delete("/mj-fasel/stream/lease",
                                      headers=self.headers("user", device),
                                      json={"leaseId": new_id})
        self.assertEqual(released.status_code, 200)
        self.assertEqual(released.json["status"], "released")

    def test_lease_requires_active_subscription_and_rejects_expired_subscription(self):
        device, _ = self.login("user")
        lease_id, required = self.acquire("user", device)
        self.assertEqual(required.status_code, 403)
        self.assertEqual(required.json["status"], "subscription_required")
        self.activate("user", device)
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute("UPDATE subscribers SET ends_at='2000-01-01T00:00:00+00:00' "
                       "WHERE uid='user'")
        expired_id, expired = self.acquire("user", device)
        self.assertEqual(expired.status_code, 403)
        self.assertEqual(expired.json["status"], "subscription_expired")

    def test_expiration_and_renewal(self):
        from datetime import UTC, datetime
        device, _ = self.login("user")
        first, second = self.make_codes(2)
        endpoint = "/mj-fasel/subscription/redeem"
        self.assertEqual(self.client.post(endpoint, headers=self.headers("user", device),
                                          json={"code": first}).json["status"], "active")
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute("UPDATE subscribers SET ends_at = '2020-01-01T00:00:00+00:00' "
                       "WHERE uid = 'user'")
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", device)).json["status"], "expired")
        renewed = self.client.post(endpoint, headers=self.headers("user", device),
                                   json={"code": second})
        self.assertEqual(renewed.json["status"], "active")
        self.assertEqual(self.service.next_month(datetime(2024, 1, 31, tzinfo=UTC)).day, 29)
        self.assertEqual(self.service.next_month(datetime(2025, 1, 31, tzinfo=UTC)).day, 28)

    def test_rate_limit_rejects_ninth_invalid_code(self):
        device, _ = self.login("user")
        for _ in range(8):
            self.assertEqual(self.client.post("/mj-fasel/subscription/redeem",
                                              headers=self.headers("user", device),
                                              json={"code": "MF-" + "0" * 32}).status_code, 422)
        self.assertEqual(self.client.post("/mj-fasel/subscription/redeem",
                                          headers=self.headers("user", device),
                                          json={"code": "MF-" + "0" * 32}).status_code, 429)


if __name__ == "__main__":
    unittest.main()
