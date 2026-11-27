import os
import sqlite3
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

os.environ["DATABASE_PATH"] = os.path.join(
    tempfile.gettempdir(), "gps_attendance_test_import.db"
)

from app import create_app


class LocationApiTest(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.app = create_app(
            database_path=os.path.join(self.temp_dir.name, "attendance.db"),
            bootstrap_admin_email="admin@example.com",
            bootstrap_admin_password="Secure@Password2026",
        )
        self.app.config["TESTING"] = True
        self.client = self.app.test_client()

    def tearDown(self):
        self.temp_dir.cleanup()

    def _login(self, email, password):
        response = self.client.post(
            "/api/auth/login",
            json={"email": email, "password": password},
        )
        self.assertEqual(response.status_code, 200)
        return response.get_json()["token"]

    def test_registration_requires_admin_approval(self):
        response = self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kantor Kas",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(response.status_code, 201)
        pending_login = self.client.post(
            "/api/auth/login",
            json={
                "email": "new@example.com",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(pending_login.status_code, 403)
        self.assertEqual(pending_login.get_json()["code"], "pending")

    def test_location_traces_are_authenticated_and_shift_limited(self):
        self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kantor Kas",
                "password": "Secure@Password2026",
            },
        )
        admin_token = self._login("admin@example.com", "Secure@Password2026")
        pending = self.client.get(
            "/api/admin/employees?status=PENDING",
            headers={"Authorization": f"Bearer {admin_token}"},
        ).get_json()["employees"][0]
        self.client.patch(
            f"/api/admin/employees/{pending['id']}",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={"status": "ACTIVE"},
        )
        employee_token = self._login("new@example.com", "Secure@Password2026")
        fixed_now = datetime.now(timezone(timedelta(hours=7))).replace(
            hour=10, minute=15, second=0, microsecond=0
        )
        date_text = fixed_now.strftime("%Y-%m-%d")

        def create_trace(time_text):
            return self.client.post(
                "/api/location-traces",
                headers={"Authorization": f"Bearer {employee_token}"},
                json={
                    "recordedAt": f"{date_text}T{time_text}:00+07:00",
                    "latitude": -6.75,
                    "longitude": 111.05,
                    "accuracy": 8.5,
                    "address": "Desa/Kel. Puri, Kecamatan Pati",
                },
            )

        with patch("app._utc_now", return_value=fixed_now.astimezone(timezone.utc)):
            self.assertEqual(create_trace("10:00").status_code, 403)
            self.client.post(
                "/api/attendance/check-in",
                headers={"Authorization": f"Bearer {employee_token}"},
            )
            self.assertEqual(create_trace("10:00").status_code, 201)
            self.assertEqual(create_trace("10:05").status_code, 429)
            self.assertEqual(create_trace("10:10").status_code, 201)
            self.assertEqual(create_trace("16:30").status_code, 403)

            forbidden = self.client.get(
                f"/api/admin/location-traces?date={date_text}",
                headers={"Authorization": f"Bearer {employee_token}"},
            )
            self.assertEqual(forbidden.status_code, 403)

            traces = self.client.get(
                f"/api/admin/location-traces?date={date_text}",
                headers={"Authorization": f"Bearer {admin_token}"},
            )
            self.assertEqual(traces.status_code, 200)
            self.assertEqual(len(traces.get_json()["traces"]), 2)
            self.assertEqual(
                traces.get_json()["traces"][0]["address"],
                "Desa/Kel. Puri, Kecamatan Pati",
            )

            self.client.post(
                "/api/attendance/check-out",
                headers={"Authorization": f"Bearer {employee_token}"},
            )
            self.assertEqual(create_trace("10:20").status_code, 403)

    def test_existing_location_database_migrates_address_column(self):
        database_path = os.path.join(self.temp_dir.name, "legacy.db")
        connection = sqlite3.connect(database_path)
        try:
            connection.execute(
                """
                CREATE TABLE location_traces (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    user_id INTEGER NOT NULL,
                    recorded_at TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    accuracy REAL NOT NULL
                )
                """
            )
            connection.commit()
        finally:
            connection.close()

        create_app(database_path=database_path)

        connection = sqlite3.connect(database_path)
        try:
            columns = {
                row[1] for row in connection.execute("PRAGMA table_info(location_traces)")
            }
        finally:
            connection.close()
        self.assertIn("address", columns)


if __name__ == "__main__":
    unittest.main()
