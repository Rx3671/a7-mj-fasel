"""Isolated protocol tests; Firebase Admin token verification is replaced by a fake."""

from contextlib import closing
import importlib.util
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

    def login(self, uid, device_id=None):
        device_id = device_id or str(uuid4())
        response = self.client.post("/mj-fasel/session", headers=self.headers(uid),
                                    json={"deviceId": device_id, "platform": "ios",
                                          "deviceName": "Test iPhone"})
        self.assertEqual(response.status_code, 200)
        return (device_id, response.json["sessionToken"]), response.json

    def make_codes(self, count=1):
        response = self.client.post("/mj-fasel/admin/codes",
                                    headers=self.headers("admin"), json={"count": count})
        self.assertEqual(response.status_code, 200)
        return [item["code"] for item in response.json]

    def test_authentication_and_device_validation(self):
        self.assertEqual(self.client.get("/mj-fasel/subscription").status_code, 401)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user")).status_code, 401)
        self.assertEqual(self.client.get("/mj-fasel/admin/codes",
                                         headers=self.headers("user")).status_code, 403)
        self.assertEqual(self.client.post("/mj-fasel/session", headers=self.headers("user"),
                                          json={"deviceId": "forged"}).status_code, 400)
        self.assertEqual(self.client.post("/mj-fasel/session", headers=self.headers("user"),
                                          json={"deviceId": str(uuid4()), "platform": []}).status_code, 400)
        self.assertEqual(self.client.post("/mj-fasel/session", headers=self.headers("user"),
                                          json={"deviceId": str(uuid4()), "deviceName": "x" * 81}).status_code, 400)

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
        self.assertEqual(record, ("user", device[0], "ios", "Test iPhone"))
        stranger, _ = self.login("stranger")
        self.assertEqual(self.client.post(url, headers=self.headers("stranger", stranger),
                                          json={"code": code}).status_code, 422)

    def test_new_device_invalidates_old_and_old_logout_cannot_revoke_new(self):
        old, _ = self.login("user")
        current, response = self.login("user")
        self.assertTrue(response["otherDeviceSignedOut"])
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", old)).json,
                         {"status": "other_device"})
        self.assertEqual(self.client.delete("/mj-fasel/session",
                                            headers=self.headers("user", old)).status_code, 409)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", current)).status_code, 200)
        self.assertEqual(self.client.delete("/mj-fasel/session",
                                            headers=self.headers("user", current)).status_code, 204)
        self.assertEqual(self.client.get("/mj-fasel/subscription",
                                         headers=self.headers("user", current)).status_code, 409)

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
