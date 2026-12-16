import io
import os
import sqlite3
import tempfile
import unittest
import zipfile
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

from docx import Document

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
        missing_unit = self.client.post(
            "/api/auth/register",
            json={
                "name": "Tanpa Unit",
                "email": "without-unit@example.com",
                "office": "Kantor Kas",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(missing_unit.status_code, 400)

        response = self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kantor Kas",
                "unitCode": "PURI",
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

    def test_admin_can_create_and_login_with_employee_id(self):
        admin_token = self._login("admin@example.com", "Secure@Password2026")
        response = self.client.post(
            "/api/admin/employees",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={
                "name": "Pegawai ID",
                "employeeId": "PGW-001",
                "unitCode": "PURI",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.get_json()["user"]["employeeId"], "PGW-001")

        login = self.client.post(
            "/api/auth/login",
            json={
                "employeeId": "PGW-001",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(login.status_code, 200)

    def test_bootstrap_admin_can_use_numeric_employee_id(self):
        app = create_app(
            database_path=os.path.join(self.temp_dir.name, "admin-id.db"),
            bootstrap_admin_id="1025",
            bootstrap_admin_password="Secure@Password2026",
        )
        client = app.test_client()
        login = client.post(
            "/api/auth/login",
            json={
                "email": "1025",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(login.status_code, 200)
        self.assertEqual(login.get_json()["user"]["role"], "admin")
        self.assertEqual(login.get_json()["user"]["employeeId"], "1025")

    def test_self_registration_accepts_employee_id_and_waits_for_approval(self):
        response = self.client.post(
            "/api/auth/register",
            json={
                "name": "Pendaftar ID",
                "employeeId": "PGW-REG-001",
                "unitCode": "PURI",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.get_json()["user"]["employeeId"], "PGW-REG-001")

        login = self.client.post(
            "/api/auth/login",
            json={
                "employeeId": "PGW-REG-001",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(login.status_code, 403)
        self.assertEqual(login.get_json()["code"], "pending")

    def test_admin_can_edit_and_deactivate_employee_without_deleting_history(self):
        registration = self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Lama",
                "email": "old@example.com",
                "office": "Kantor Lama",
                "unitCode": "PURI",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(registration.status_code, 201)
        admin_token = self._login("admin@example.com", "Secure@Password2026")
        headers = {"Authorization": f"Bearer {admin_token}"}
        employee = self.client.get(
            "/api/admin/employees?status=PENDING",
            headers=headers,
        ).get_json()["employees"][0]
        self.client.patch(
            f"/api/admin/employees/{employee['id']}",
            headers=headers,
            json={"status": "ACTIVE"},
        )

        connection = sqlite3.connect(self.app.config["DATABASE_PATH"])
        try:
            connection.execute(
                """
                INSERT INTO location_traces
                    (user_id, recorded_at, latitude, longitude, accuracy, address)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                (employee["id"], "2026-01-01T10:00:00+07:00", -6.75, 111.05, 8.0, ""),
            )
            connection.commit()
        finally:
            connection.close()

        updated = self.client.patch(
            f"/api/admin/employees/{employee['id']}",
            headers=headers,
            json={
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kantor Pusat Operasional",
                "unitCode": "PUSAT",
            },
        )
        self.assertEqual(updated.status_code, 200)
        self.assertEqual(
            updated.get_json(),
            {
                "id": employee["id"],
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kantor Pusat Operasional",
                "unit_code": "PUSAT",
            },
        )

        duplicate_email = self.client.patch(
            f"/api/admin/employees/{employee['id']}",
            headers=headers,
            json={"email": "admin@example.com"},
        )
        self.assertEqual(duplicate_email.status_code, 409)

        deactivated = self.client.patch(
            f"/api/admin/employees/{employee['id']}",
            headers=headers,
            json={"status": "INACTIVE"},
        )
        self.assertEqual(deactivated.status_code, 200)
        active = self.client.get("/api/admin/employees?status=ACTIVE", headers=headers)
        self.assertEqual(active.get_json()["employees"], [])
        inactive = self.client.get(
            "/api/admin/employees?status=INACTIVE",
            headers=headers,
        ).get_json()["employees"]
        self.assertEqual(inactive[0]["email"], "new@example.com")
        inactive_login = self.client.post(
            "/api/auth/login",
            json={
                "email": "new@example.com",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(inactive_login.status_code, 403)

        connection = sqlite3.connect(self.app.config["DATABASE_PATH"])
        try:
            trace_count = connection.execute(
                "SELECT COUNT(*) FROM location_traces WHERE user_id = ?",
                (employee["id"],),
            ).fetchone()[0]
        finally:
            connection.close()
        self.assertEqual(trace_count, 1)

    def test_location_traces_are_authenticated_and_shift_limited(self):
        self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kantor Kas",
                "unitCode": "PURI",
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
            self.assertEqual(
                self.client.post(
                    "/api/attendance/check-in",
                    headers={"Authorization": f"Bearer {employee_token}"},
                ).status_code,
                403,
            )
            check_in = self.client.post(
                "/api/absensi",
                headers={"Authorization": f"Bearer {employee_token}"},
                json={
                    "type": "CHECK_IN",
                    "recordedAt": fixed_now.isoformat(),
                    "latitude": -6.746330,
                    "longitude": 111.028010,
                    "accuracy": 100.0,
                    "address": "Kas Puri, Pati",
                    "imageData": "data:image/png;base64,aGVsbG8=",
                },
            )
            self.assertEqual(check_in.status_code, 201)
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

            check_out = self.client.post(
                "/api/absensi",
                headers={"Authorization": f"Bearer {employee_token}"},
                json={
                    "type": "CHECK_OUT",
                    "recordedAt": fixed_now.isoformat(),
                    "latitude": -6.747130,
                    "longitude": 111.028010,
                    "accuracy": 8.0,
                    "address": "Kas Puri, Pati",
                    "imageData": "data:image/png;base64,aGVsbG8=",
                },
            )
            self.assertEqual(check_out.status_code, 201)
            self.assertEqual(check_out.get_json()["statusCode"], 13)
            self.assertEqual(create_trace("10:20").status_code, 403)

    def test_attendance_requires_unit_geofence_accuracy_and_saves_photo(self):
        units = self.client.get("/api/units").get_json()["units"]
        self.assertEqual(len(units), 18)
        coordinates = {unit["code"]: unit for unit in units}
        self.assertEqual(coordinates["TAYU"]["latitude"], -6.539480)
        self.assertEqual(coordinates["CLUWAK"]["longitude"], 110.914970)

        registration = self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Baru",
                "email": "new@example.com",
                "office": "Kas Puri",
                "unitCode": "PURI",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(registration.status_code, 201)
        admin_token = self._login("admin@example.com", "Secure@Password2026")
        admin_headers = {"Authorization": f"Bearer {admin_token}"}
        pending = self.client.get(
            "/api/admin/employees?status=PENDING",
            headers=admin_headers,
        ).get_json()["employees"][0]
        approved = self.client.patch(
            f"/api/admin/employees/{pending['id']}",
            headers=admin_headers,
            json={"status": "ACTIVE"},
        )
        self.assertEqual(approved.status_code, 200)
        employee_token = self._login("new@example.com", "Secure@Password2026")
        headers = {"Authorization": f"Bearer {employee_token}"}
        fixed_now = datetime.now(timezone(timedelta(hours=7))).replace(
            hour=10, minute=15, second=0, microsecond=0
        )
        payload = {
            "type": "CHECK_IN",
            "recordedAt": fixed_now.isoformat(),
            "latitude": -6.747130,
            "longitude": 111.028010,
            "accuracy": 8.0,
            "altitude": 12.0,
            "address": "Kas Puri, Pati",
            "imageData": "data:image/png;base64,aGVsbG8=",
        }

        with patch("app._utc_now", return_value=fixed_now.astimezone(timezone.utc)):
            outside = self.client.post(
                "/api/absensi",
                headers=headers,
                json={**payload, "latitude": -6.750000},
            )
            self.assertEqual(outside.status_code, 403)
            self.assertEqual(outside.get_json()["code"], "outside_geofence")

            inaccurate = self.client.post(
                "/api/attendance/records",
                headers=headers,
                json={**payload, "accuracy": 300.1},
            )
            self.assertEqual(inaccurate.status_code, 403)
            self.assertEqual(inaccurate.get_json()["code"], "location_accuracy")

            accepted = self.client.post(
                "/api/absensi",
                headers=headers,
                json={**payload, "accuracy": 300.0},
            )
            self.assertEqual(accepted.status_code, 201)
            self.assertEqual(accepted.get_json()["status"], "success")
            self.assertEqual(accepted.get_json()["validity"], "VALID")
            self.assertEqual(accepted.get_json()["statusCode"], 11)
            self.assertLessEqual(accepted.get_json()["distanceMeters"], 100)
            admin_photo = self.client.get(
                f"/api/attendance/records/{accepted.get_json()['id']}/photo",
                headers=admin_headers,
            )
            self.assertEqual(admin_photo.status_code, 200)
            self.assertTrue(
                admin_photo.get_json()["imageData"].startswith("data:image/png;")
            )
            self.assertEqual(
                self.client.get(
                    f"/api/attendance/records/{accepted.get_json()['id']}/photo",
                    headers=headers,
                ).status_code,
                200,
            )

            session = self.client.get(
                "/api/attendance/session",
                headers=headers,
            )
            self.assertTrue(session.get_json()["active"])

        checkout_time = fixed_now.replace(hour=16, minute=30)
        with patch(
            "app._utc_now",
            return_value=checkout_time.astimezone(timezone.utc),
        ):
            checkout = self.client.post(
                "/api/absensi",
                headers=headers,
                json={
                    **payload,
                    "type": "CHECK_OUT",
                    "recordedAt": checkout_time.isoformat(),
                },
            )
            self.assertEqual(checkout.status_code, 201)
            self.assertEqual(checkout.get_json()["statusCode"], 12)

        connection = sqlite3.connect(self.app.config["DATABASE_PATH"])
        try:
            row = connection.execute(
                """
                SELECT photo_path, status_code
                FROM attendance_records
                WHERE user_id = ? AND type = 'CHECK_IN'
                """,
                (pending["id"],),
            ).fetchone()
        finally:
            connection.close()
        self.assertIsNotNone(row)
        self.assertEqual(row[1], 11)
        saved_photo = os.path.join(
            self.temp_dir.name, "attendance_photos", row[0]
        )
        with open(saved_photo, "rb") as photo:
            self.assertEqual(photo.read(), b"hello")

        records = self.client.get(
            "/api/attendance/records",
            headers=headers,
        ).get_json()["records"]
        self.assertTrue(all(record["validity"] == "VALID" for record in records))
        self.assertTrue(all(record["unitName"] == "Kas Puri" for record in records))

        report = self.client.get(
            "/api/admin/rekap-bulanan/export",
            headers=admin_headers,
            query_string={
                "bulan": fixed_now.strftime("%Y-%m"),
                "unitCode": "PURI",
                "employeeId": str(pending["id"]),
            },
        )
        self.assertEqual(report.status_code, 200)
        document = Document(io.BytesIO(report.data))
        report_text = "\n".join(
            cell.text
            for table in document.tables
            for row in table.rows
            for cell in row.cells
        )
        self.assertIn("Pegawai Baru", report_text)
        self.assertIn("Terlambat", report_text)
        self.assertIn("Sesuai Jam Pulang", report_text)
        self.assertIn("VALID", report_text)
        self.assertNotIn("11: Terlambat", report_text)
        self.assertNotIn("12: ", report_text)

        employee_report = self.client.get(
            "/api/admin/rekap-bulanan/export",
            headers=headers,
            query_string={"bulan": fixed_now.strftime("%Y-%m")},
        )
        self.assertEqual(employee_report.status_code, 403)
        invalid_month = self.client.get(
            "/api/admin/rekap-bulanan/export",
            headers=admin_headers,
            query_string={"bulan": "2026-13"},
        )
        self.assertEqual(invalid_month.status_code, 400)

        photos_zip = self.client.get(
            "/api/admin/rekap-bulanan/zip-foto",
            headers=admin_headers,
            query_string={
                "bulan": fixed_now.strftime("%Y-%m"),
                "unitCode": "PURI",
            },
        )
        self.assertEqual(photos_zip.status_code, 200)
        with zipfile.ZipFile(io.BytesIO(photos_zip.data)) as archive:
            photo_names = archive.namelist()
        self.assertEqual(len(photo_names), 2)
        self.assertTrue(
            all(name.startswith("Kas Puri/Pegawai Baru - new@example.com/") for name in photo_names)
        )

        second_registration = self.client.post(
            "/api/auth/register",
            json={
                "name": "Pegawai Kedua",
                "email": "second@example.com",
                "office": "Kas Puri",
                "unitCode": "PURI",
                "password": "Secure@Password2026",
            },
        )
        self.assertEqual(second_registration.status_code, 201)
        second_pending = self.client.get(
            "/api/admin/employees?status=PENDING",
            headers=admin_headers,
        ).get_json()["employees"][0]
        second_approval = self.client.patch(
            f"/api/admin/employees/{second_pending['id']}",
            headers=admin_headers,
            json={"status": "ACTIVE"},
        )
        self.assertEqual(second_approval.status_code, 200)
        second_token = self._login("second@example.com", "Secure@Password2026")
        with patch("app._utc_now", return_value=fixed_now.astimezone(timezone.utc)):
            second_check_in = self.client.post(
                "/api/absensi",
                headers={"Authorization": f"Bearer {second_token}"},
                json=payload,
            )
        self.assertEqual(second_check_in.status_code, 201)

        employee_docs_zip = self.client.get(
            "/api/admin/rekap-bulanan/zip-docx",
            headers=admin_headers,
            query_string={
                "bulan": fixed_now.strftime("%Y-%m"),
                "unitCode": "PURI",
            },
        )
        self.assertEqual(employee_docs_zip.status_code, 200)
        with zipfile.ZipFile(io.BytesIO(employee_docs_zip.data)) as archive:
            docx_names = [
                name for name in archive.namelist() if name.endswith(".docx")
            ]
            self.assertEqual(len(docx_names), 2)
            employee_documents = []
            for name in docx_names:
                document = Document(io.BytesIO(archive.read(name)))
                document_text = "\n".join(
                    [paragraph.text for paragraph in document.paragraphs]
                    + [
                        cell.text
                        for table in document.tables
                        for row in table.rows
                        for cell in row.cells
                    ]
                )
                employee_documents.append(document_text)
        self.assertEqual(len(employee_documents), 2)
        self.assertTrue(
            any("Pegawai Baru" in text for text in employee_documents)
        )
        self.assertTrue(
            any("Pegawai Kedua" in text for text in employee_documents)
        )

        record_by_type = {record["type"]: record for record in records}
        check_in_id = record_by_type["CHECK_IN"]["id"]
        check_out_id = record_by_type["CHECK_OUT"]["id"]
        checkout_photo = os.path.join(
            self.temp_dir.name,
            "attendance_photos",
            record_by_type["CHECK_OUT"]["photoPath"],
        )
        self.assertEqual(
            self.client.delete(
                f"/api/attendance/records/{check_in_id}",
                headers=admin_headers,
            ).status_code,
            403,
        )
        delete_checkout = self.client.delete(
            f"/api/attendance/records/{check_out_id}",
            headers=headers,
        )
        self.assertEqual(delete_checkout.status_code, 200)
        self.assertTrue(delete_checkout.get_json()["photoDeleted"])
        self.assertFalse(os.path.exists(checkout_photo))
        self.assertTrue(
            self.client.get(
                "/api/attendance/session",
                headers=headers,
            ).get_json()["active"]
        )

        with patch(
            "app._utc_now",
            return_value=checkout_time.astimezone(timezone.utc),
        ):
            repeated_checkout = self.client.post(
                "/api/absensi",
                headers=headers,
                json={
                    **payload,
                    "type": "CHECK_OUT",
                    "recordedAt": checkout_time.isoformat(),
                },
            )
        self.assertEqual(repeated_checkout.status_code, 201)
        updated_records = self.client.get(
            "/api/attendance/records",
            headers=headers,
        ).get_json()["records"]
        repeated_checkout_photo = os.path.join(
            self.temp_dir.name,
            "attendance_photos",
            next(
                record["photoPath"]
                for record in updated_records
                if record["type"] == "CHECK_OUT"
            ),
        )

        connection = sqlite3.connect(self.app.config["DATABASE_PATH"])
        try:
            connection.execute(
                """
                INSERT INTO location_traces
                    (user_id, recorded_at, latitude, longitude, accuracy, address)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                (
                    pending["id"],
                    fixed_now.isoformat(),
                    -6.747130,
                    111.028010,
                    8.0,
                    "Kas Puri, Pati",
                ),
            )
            connection.commit()
        finally:
            connection.close()

        delete_checkin = self.client.delete(
            f"/api/attendance/records/{check_in_id}",
            headers=headers,
        )
        self.assertEqual(delete_checkin.status_code, 200)
        self.assertEqual(delete_checkin.get_json()["deletedRecords"], 2)
        self.assertTrue(delete_checkin.get_json()["photoDeleted"])
        self.assertFalse(os.path.exists(saved_photo))
        self.assertFalse(os.path.exists(repeated_checkout_photo))
        self.assertFalse(
            self.client.get(
                "/api/attendance/session",
                headers=headers,
            ).get_json()["checkedIn"]
        )

        connection = sqlite3.connect(self.app.config["DATABASE_PATH"])
        try:
            trace_count = connection.execute(
                "SELECT COUNT(*) FROM location_traces WHERE user_id = ?",
                (pending["id"],),
            ).fetchone()[0]
        finally:
            connection.close()
        self.assertEqual(trace_count, 0)

        with patch(
            "app._utc_now",
            return_value=fixed_now.astimezone(timezone.utc),
        ):
            repeated_checkin = self.client.post(
                "/api/absensi",
                headers=headers,
                json=payload,
            )
        self.assertEqual(repeated_checkin.status_code, 201)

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
