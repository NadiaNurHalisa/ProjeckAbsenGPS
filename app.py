import base64
import binascii
import hashlib
import io
import math
import os
import re
import secrets
import sqlite3
import zipfile
from datetime import datetime, timedelta, timezone
from contextlib import contextmanager
from functools import wraps
from pathlib import Path

from docx import Document
from docx.enum.section import WD_ORIENT
from docx.shared import Inches, Pt
from flask import Flask, g, jsonify, request, send_file, send_from_directory
from flask_cors import CORS
from werkzeug.security import check_password_hash, generate_password_hash

JAKARTA = timezone(timedelta(hours=7), name="WIB")
WORK_START = (7, 30)
WORK_END = (16, 30)
TOKEN_LIFETIME = timedelta(days=30)
PASSWORD_PATTERN = re.compile(
    r"^(?=.*[a-z])(?=.*[A-Z])(?=.*[0-9])(?=.*[^A-Za-z0-9]).{12,128}$"
)
SITE_DIR = Path(__file__).resolve().parent / "build" / "web"
MAX_LOCATION_ACCURACY_METERS = 300.0
LOKASI_UNIT = {
    "PUSAT": {"nama": "Kantor Pusat Operasional", "lat": -6.754660, "lng": 111.035130, "radius": 100.0},
    "JAKEN": {"nama": "Kas Jaken", "lat": -6.773000, "lng": 111.226920, "radius": 100.0},
    "PURI": {"nama": "Kas Puri", "lat": -6.747130, "lng": 111.028010, "radius": 100.0},
    "TAMBAKROMO": {"nama": "Kas Tambakromo", "lat": -6.874820, "lng": 111.046190, "radius": 100.0},
    "MARGOYOSO": {"nama": "Kas Margoyoso", "lat": -6.610861, "lng": 111.053528, "radius": 100.0},
    "JAKENAN": {"nama": "Kas Jakenan", "lat": -6.761639, "lng": 111.165194, "radius": 100.0},
    "WINONG": {"nama": "Kas Winong", "lat": -6.803266, "lng": 111.102280, "radius": 100.0},
    "DUKUHSETI": {"nama": "Kas Dukuh Seti", "lat": -6.466325, "lng": 111.036247, "radius": 100.0},
    "SUKOLILO": {"nama": "Kas Sukolilo", "lat": -6.933317, "lng": 110.917274, "radius": 100.0},
    "GUNUNGWUNGKAL": {"nama": "Kas Gunungwungkal", "lat": -6.566654, "lng": 110.986397, "radius": 100.0},
    "BATANGAN": {"nama": "Kas Batangan", "lat": -6.709417, "lng": 111.230111, "radius": 100.0},
    "PUCAKWANGI": {"nama": "Kas Pucakwangi", "lat": -6.835970, "lng": 111.171806, "radius": 100.0},
    "JUWANA": {"nama": "Cabang Juwana", "lat": -6.719645, "lng": 111.146347, "radius": 100.0},
    "TRANGKIL": {"nama": "Kas Trangkil", "lat": -6.667648, "lng": 111.070412, "radius": 100.0},
    "TAYU": {"nama": "Cabang Tayu", "lat": -6.539480, "lng": 111.047920, "radius": 100.0},
    "KAYEN": {"nama": "Kas Kayen", "lat": -6.894415, "lng": 110.986061, "radius": 100.0},
    "CLUWAK": {"nama": "Kas Cluwak", "lat": -6.522500, "lng": 110.914970, "radius": 100.0},
    "GEMBONG": {"nama": "Kas Gembong", "lat": -6.710108, "lng": 110.944015, "radius": 100.0},
}


def _utc_now():
    return datetime.now(timezone.utc)


def _serialize_user(row):
    return {
        "id": row["id"],
        "name": row["name"],
        "employeeId": row["email"],
        "email": row["email"],
        "office": row["office"],
        "unitCode": row["unit_code"] if "unit_code" in row.keys() else None,
        "role": row["role"],
        "status": row["status"],
    }


def _validate_password(password):
    return isinstance(password, str) and PASSWORD_PATTERN.fullmatch(password)


def _hash_token(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def _decode_data_url(value, allowed_mime_types, max_bytes):
    if not isinstance(value, str) or "," not in value:
        raise ValueError("Format file tidak valid.")
    header, encoded = value.split(",", 1)
    mime_type = header.removeprefix("data:").removesuffix(";base64")
    if not header.endswith(";base64") or mime_type not in allowed_mime_types:
        raise ValueError("Format file tidak didukung.")
    try:
        content = base64.b64decode(encoded, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ValueError("Isi file tidak valid.") from exc
    if not content or len(content) > max_bytes:
        raise ValueError("Ukuran file melewati batas.")
    return mime_type, content


def _haversine_meters(latitude, longitude, target_latitude, target_longitude):
    earth_radius_meters = 6_371_000
    latitude_delta = math.radians(target_latitude - latitude)
    longitude_delta = math.radians(target_longitude - longitude)
    haversine = (
        math.sin(latitude_delta / 2) ** 2
        + math.cos(math.radians(latitude))
        * math.cos(math.radians(target_latitude))
        * math.sin(longitude_delta / 2) ** 2
    )
    return earth_radius_meters * 2 * math.atan2(
        math.sqrt(haversine), math.sqrt(1 - haversine)
    )


def create_app(
    database_path=None,
    bootstrap_admin_email=None,
    bootstrap_admin_password=None,
    bootstrap_admin_id=None,
):
    app = Flask(__name__)
    app.config["MAX_CONTENT_LENGTH"] = 6 * 1024 * 1024
    default_db = Path(__file__).resolve().parent / "data" / "attendance.db"
    app.config["DATABASE_PATH"] = str(database_path or os.getenv("DATABASE_PATH", default_db))
    app.config["PHOTO_STORAGE_DIR"] = os.getenv(
        "PHOTO_STORAGE_DIR",
        str(Path(app.config["DATABASE_PATH"]).parent / "attendance_photos"),
    )
    CORS(app, resources={r"/api/*": {"origins": os.getenv("CORS_ORIGINS", "*")}})

    def connect_db():
        db_path = Path(app.config["DATABASE_PATH"])
        db_path.parent.mkdir(parents=True, exist_ok=True)
        connection = sqlite3.connect(str(db_path), timeout=10)
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        return connection

    @contextmanager
    def managed_connection():
        connection = connect_db()
        try:
            with connection:
                yield connection
        finally:
            connection.close()

    def initialize_db():
        with managed_connection() as connection:
            connection.executescript(
                """
                CREATE TABLE IF NOT EXISTS units (
                    code TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    radius REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS users (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    email TEXT NOT NULL UNIQUE,
                    office TEXT NOT NULL,
                    unit_code TEXT,
                    password_hash TEXT NOT NULL,
                    role TEXT NOT NULL CHECK (role IN ('admin', 'pegawai')),
                    status TEXT NOT NULL CHECK (status IN ('PENDING', 'ACTIVE', 'REJECTED', 'INACTIVE')),
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS sessions (
                    token_hash TEXT PRIMARY KEY,
                    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    expires_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS location_traces (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    recorded_at TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    accuracy REAL NOT NULL,
                    address TEXT NOT NULL DEFAULT ''
                );
                CREATE TABLE IF NOT EXISTS attendance_sessions (
                    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    attendance_date TEXT NOT NULL,
                    check_in_at TEXT NOT NULL,
                    check_out_at TEXT,
                    PRIMARY KEY (user_id, attendance_date)
                );
                CREATE TABLE IF NOT EXISTS attendance_records (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    attendance_date TEXT NOT NULL,
                    type TEXT NOT NULL CHECK (type IN ('CHECK_IN', 'CHECK_OUT')),
                    recorded_at TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    accuracy REAL NOT NULL,
                    altitude REAL NOT NULL DEFAULT 0,
                    heading REAL,
                    address TEXT NOT NULL DEFAULT '',
                    image_data TEXT NOT NULL,
                    has_permit INTEGER NOT NULL DEFAULT 0,
                    late_minutes INTEGER,
                    early_leave_minutes INTEGER,
                    status_code INTEGER,
                    status_label TEXT NOT NULL,
                    photo_path TEXT,
                    UNIQUE (user_id, attendance_date, type)
                );
                CREATE TABLE IF NOT EXISTS leave_requests (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    reason TEXT NOT NULL,
                    details TEXT NOT NULL DEFAULT '',
                    start_date TEXT NOT NULL,
                    end_date TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    attachment_name TEXT,
                    attachment_mime_type TEXT,
                    attachment_data TEXT,
                    status TEXT NOT NULL DEFAULT 'PENDING'
                        CHECK (status IN ('PENDING', 'APPROVED', 'REJECTED'))
                );
                CREATE INDEX IF NOT EXISTS idx_location_traces_user_time
                    ON location_traces(user_id, recorded_at);
                CREATE INDEX IF NOT EXISTS idx_attendance_records_date
                    ON attendance_records(attendance_date, user_id);
                CREATE INDEX IF NOT EXISTS idx_leave_requests_dates
                    ON leave_requests(start_date, end_date, status);
                """
            )
            for code, unit in LOKASI_UNIT.items():
                connection.execute(
                    """
                    INSERT INTO units (code, name, latitude, longitude, radius)
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(code) DO UPDATE SET
                        name = excluded.name,
                        latitude = excluded.latitude,
                        longitude = excluded.longitude,
                        radius = excluded.radius
                    """,
                    (
                        code,
                        unit["nama"],
                        unit["lat"],
                        unit["lng"],
                        unit["radius"],
                    ),
                )
            user_columns = {
                row["name"] for row in connection.execute("PRAGMA table_info(users)")
            }
            if "unit_code" not in user_columns:
                connection.execute("ALTER TABLE users ADD COLUMN unit_code TEXT")
            attendance_columns = {
                row["name"]
                for row in connection.execute("PRAGMA table_info(attendance_records)")
            }
            if "status_code" not in attendance_columns:
                connection.execute(
                    "ALTER TABLE attendance_records ADD COLUMN status_code INTEGER"
                )
            if "photo_path" not in attendance_columns:
                connection.execute(
                    "ALTER TABLE attendance_records ADD COLUMN photo_path TEXT"
                )
            trace_columns = {
                row["name"]
                for row in connection.execute("PRAGMA table_info(location_traces)")
            }
            if "address" not in trace_columns:
                connection.execute(
                    "ALTER TABLE location_traces "
                    "ADD COLUMN address TEXT NOT NULL DEFAULT ''"
                )

            admin_id = (
                bootstrap_admin_id or os.getenv("BOOTSTRAP_ADMIN_ID", "")
            ).strip()
            email = (
                bootstrap_admin_email or os.getenv("BOOTSTRAP_ADMIN_EMAIL", "")
            ).strip().lower()
            admin_identifier = admin_id or email
            password = bootstrap_admin_password or os.getenv("BOOTSTRAP_ADMIN_PASSWORD", "")
            if admin_identifier and password:
                if not admin_id and not re.fullmatch(
                    r"[^@\s]+@[^@\s]+\.[^@\s]+", admin_identifier
                ):
                    raise ValueError("BOOTSTRAP_ADMIN_EMAIL must be a valid email address.")
                if not _validate_password(password):
                    raise ValueError(
                        "BOOTSTRAP_ADMIN_PASSWORD must be 12-128 characters and include "
                        "uppercase, lowercase, a number, and a symbol."
                    )
                existing = connection.execute(
                    "SELECT id, role FROM users WHERE email = ?",
                    (admin_identifier,),
                ).fetchone()
                if existing is None:
                    connection.execute(
                        """
                        INSERT INTO users
                            (name, email, office, password_hash, role, status, created_at)
                        VALUES (?, ?, ?, ?, 'admin', 'ACTIVE', ?)
                        """,
                        (
                            os.getenv("BOOTSTRAP_ADMIN_NAME", "Administrator"),
                            admin_identifier,
                            "Administrasi",
                            generate_password_hash(password, method="scrypt"),
                            _utc_now().isoformat(),
                        ),
                    )
                elif existing["role"] != "admin":
                    raise ValueError(
                        "The bootstrap admin ID already belongs to a non-admin account."
                    )

    initialize_db()

    @app.before_request
    def open_request_db():
        g.db = connect_db()

    @app.teardown_request
    def close_request_db(_error=None):
        db = g.pop("db", None)
        if db is not None:
            db.close()

    def error(message, status, code=None):
        body = {"error": message}
        if code:
            body["code"] = code
        return jsonify(body), status

    def request_payload():
        payload = request.get_json(silent=True)
        return payload if isinstance(payload, dict) else {}

    def create_account(
        name, identifier, office, unit_code, password, role, status,
        require_email=False,
    ):
        if not all(
            isinstance(value, str)
            for value in (name, identifier, office, password)
        ):
            return None, ("Data akun tidak valid.", 400)
        if role == "pegawai" and (
            not isinstance(unit_code, str) or unit_code not in LOKASI_UNIT
        ):
            return None, ("Unit penugasan pegawai tidak valid.", 400)
        if role == "pegawai":
            office = LOKASI_UNIT[unit_code]["nama"]
        normalized_identifier = identifier.strip()
        if not name.strip() or not normalized_identifier or not office.strip():
            return None, ("Nama, ID Pegawai, dan Kantor Kas wajib diisi.", 400)
        if require_email:
            normalized_identifier = normalized_identifier.lower()
            if not re.fullmatch(
                r"[^@\s]+@[^@\s]+\.[^@\s]+", normalized_identifier
            ):
                return None, ("Format email tidak valid.", 400)
        if not _validate_password(password):
            return None, (
                "Password harus 12-128 karakter dan mencakup huruf besar, huruf kecil, angka, dan simbol.",
                400,
            )
        try:
            cursor = g.db.execute(
                """
                INSERT INTO users
                    (name, email, office, unit_code, password_hash, role, status, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    name.strip(),
                    normalized_identifier,
                    office.strip(),
                    unit_code,
                    generate_password_hash(password, method="scrypt"),
                    role,
                    status,
                    _utc_now().isoformat(),
                ),
            )
            g.db.commit()
        except sqlite3.IntegrityError:
            return None, ("ID Pegawai/email sudah digunakan oleh akun lain.", 409)

        row = g.db.execute(
            "SELECT * FROM users WHERE id = ?", (cursor.lastrowid,)
        ).fetchone()
        return _serialize_user(row), None

    def require_auth(handler):
        @wraps(handler)
        def wrapper(*args, **kwargs):
            authorization = request.headers.get("Authorization", "")
            scheme, _, token = authorization.partition(" ")
            if scheme.lower() != "bearer" or not token:
                return error("Sesi login tidak valid.", 401, "unauthorized")
            row = g.db.execute(
                """
                SELECT users.*, sessions.token_hash
                FROM sessions
                JOIN users ON users.id = sessions.user_id
                WHERE sessions.token_hash = ? AND sessions.expires_at > ?
                """,
                (_hash_token(token), _utc_now().isoformat()),
            ).fetchone()
            if row is None or row["status"] != "ACTIVE":
                return error("Sesi telah berakhir atau akun tidak aktif.", 401, "unauthorized")
            g.current_user = row
            g.current_token_hash = row["token_hash"]
            return handler(*args, **kwargs)

        return wrapper

    def require_admin(handler):
        @wraps(handler)
        @require_auth
        def wrapper(*args, **kwargs):
            if g.current_user["role"] != "admin":
                return error("Akses admin diperlukan.", 403, "forbidden")
            return handler(*args, **kwargs)

        return wrapper

    def issue_session(user_id):
        token = secrets.token_urlsafe(32)
        expires = _utc_now() + TOKEN_LIFETIME
        g.db.execute(
            "INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (?, ?, ?)",
            (_hash_token(token), user_id, expires.isoformat()),
        )
        g.db.commit()
        return token

    @app.get("/api/health")
    def health():
        return jsonify({"status": "ok"})

    @app.post("/api/auth/register")
    def register():
        data = request_payload()
        user, failure = create_account(
            data.get("name", ""),
            data.get("employeeId", data.get("email", "")),
            data.get("office", ""),
            data.get("unitCode", ""),
            data.get("password", ""),
            "pegawai",
            "PENDING",
            require_email="employeeId" not in data,
        )
        if failure:
            return error(*failure)
        return jsonify(
            {
                "message": "Pendaftaran berhasil dan menunggu persetujuan admin.",
                "user": user,
            }
        ), 201

    @app.get("/api/units")
    def list_units():
        rows = g.db.execute(
            "SELECT code, name, latitude, longitude, radius FROM units ORDER BY name"
        ).fetchall()
        return jsonify(
            {
                "units": [
                    {
                        "code": row["code"],
                        "name": row["name"],
                        "latitude": row["latitude"],
                        "longitude": row["longitude"],
                        "radius": row["radius"],
                    }
                    for row in rows
                ]
            }
        )

    @app.post("/api/auth/login")
    def login():
        data = request_payload()
        identifier = str(
            data.get("employeeId", data.get("email", ""))
        ).strip()
        if "@" in identifier:
            identifier = identifier.lower()
        password = data.get("password", "")
        if not isinstance(password, str):
            return error(
                "ID Pegawai atau password salah.", 401, "invalid_credentials"
            )
        row = g.db.execute(
            "SELECT * FROM users WHERE email = ?", (identifier,)
        ).fetchone()
        if row is None or not check_password_hash(row["password_hash"], password):
            return error(
                "ID Pegawai atau password salah.", 401, "invalid_credentials"
            )
        if row["status"] == "PENDING":
            return error(
                "Akun Anda sedang menunggu persetujuan (ACC) admin.",
                403,
                "pending",
            )
        if row["status"] != "ACTIVE":
            return error("Akun Anda ditolak atau dinonaktifkan.", 403, "inactive")
        return jsonify({"token": issue_session(row["id"]), "user": _serialize_user(row)})

    @app.get("/api/auth/me")
    @require_auth
    def current_session():
        return jsonify({"user": _serialize_user(g.current_user)})

    @app.post("/api/auth/logout")
    @require_auth
    def logout():
        g.db.execute(
            "DELETE FROM sessions WHERE token_hash = ?", (g.current_token_hash,)
        )
        g.db.commit()
        return jsonify({"status": "ok"})

    @app.post("/api/attendance/check-in")
    @require_auth
    def check_in():
        if g.current_user["role"] != "pegawai":
            return error("Hanya akun pegawai yang dapat melakukan absensi.", 403)
        now = _utc_now().astimezone(JAKARTA)
        date = now.date().isoformat()
        attendance = g.db.execute(
            """
            SELECT 1 FROM attendance_records
            WHERE user_id = ? AND attendance_date = ? AND type = 'CHECK_IN'
            """,
            (g.current_user["id"], date),
        ).fetchone()
        if attendance is None:
            return error(
                "Pelacakan hanya dapat dimulai setelah absensi masuk berhasil.",
                403,
            )
        existing = g.db.execute(
            """
            SELECT check_out_at FROM attendance_sessions
            WHERE user_id = ? AND attendance_date = ?
            """,
            (g.current_user["id"], date),
        ).fetchone()
        if existing is not None and existing["check_out_at"] is not None:
            return error("Sesi kerja hari ini sudah ditutup.", 409)
        if existing is None:
            g.db.execute(
                """
                INSERT INTO attendance_sessions
                    (user_id, attendance_date, check_in_at)
                VALUES (?, ?, ?)
                """,
                (g.current_user["id"], date, now.isoformat()),
            )
            g.db.commit()
        return jsonify({"attendanceDate": date, "active": True})

    @app.post("/api/attendance/check-out")
    @require_auth
    def check_out():
        if g.current_user["role"] != "pegawai":
            return error("Hanya akun pegawai yang dapat melakukan absensi.", 403)
        now = _utc_now().astimezone(JAKARTA)
        date = now.date().isoformat()
        attendance = g.db.execute(
            """
            SELECT 1 FROM attendance_records
            WHERE user_id = ? AND attendance_date = ? AND type = 'CHECK_OUT'
            """,
            (g.current_user["id"], date),
        ).fetchone()
        if attendance is None:
            return error(
                "Pelacakan hanya dapat dihentikan setelah absensi pulang berhasil.",
                403,
            )
        cursor = g.db.execute(
            """
            UPDATE attendance_sessions
            SET check_out_at = ?
            WHERE user_id = ? AND attendance_date = ? AND check_out_at IS NULL
            """,
            (now.isoformat(), g.current_user["id"], date),
        )
        g.db.commit()
        if cursor.rowcount == 0:
            return error("Sesi kerja aktif hari ini tidak ditemukan.", 409)
        return jsonify({"attendanceDate": date, "active": False})

    @app.get("/api/attendance/session")
    @require_auth
    def get_attendance_session():
        if g.current_user["role"] != "pegawai":
            return error("Hanya akun pegawai yang memiliki sesi kerja.", 403)
        date = _utc_now().astimezone(JAKARTA).date().isoformat()
        row = g.db.execute(
            """
            SELECT check_in_at, check_out_at FROM attendance_sessions
            WHERE user_id = ? AND attendance_date = ?
            """,
            (g.current_user["id"], date),
        ).fetchone()
        return jsonify(
            {
                "attendanceDate": date,
                "checkedIn": row is not None,
                "active": row is not None and row["check_out_at"] is None,
                "checkedOut": row is not None and row["check_out_at"] is not None,
            }
        )

    def monthly_export_records():
        month = request.args.get("bulan", "")
        if not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", month):
            return None, None, error("Bulan harus berformat YYYY-MM.", 400)

        month_start = datetime.strptime(f"{month}-01", "%Y-%m-%d").date()
        next_month = (month_start.replace(day=28) + timedelta(days=4)).replace(day=1)
        unit_code = request.args.get("unitCode", "").strip()
        if unit_code and unit_code != "all" and unit_code not in LOKASI_UNIT:
            return None, None, error("Unit filter tidak valid.", 400)
        employee_id = request.args.get("employeeId", "").strip()

        query = """
            SELECT attendance_records.*, users.name AS employee_name,
                   users.email, users.office, users.unit_code,
                   units.name AS unit_name
            FROM attendance_records
            JOIN users ON users.id = attendance_records.user_id
            LEFT JOIN units ON units.code = users.unit_code
            WHERE attendance_records.attendance_date >= ?
              AND attendance_records.attendance_date < ?
        """
        params = [month_start.isoformat(), next_month.isoformat()]
        if unit_code and unit_code != "all":
            query += " AND users.unit_code = ?"
            params.append(unit_code)
        if employee_id:
            if employee_id.isdigit():
                query += " AND users.id = ?"
                params.append(int(employee_id))
            else:
                query += " AND users.email = ?"
                params.append(employee_id.lower())
        query += " ORDER BY attendance_records.attendance_date, users.name, attendance_records.type"
        return month, g.db.execute(query, params).fetchall(), None

    def _export_status_text(record):
        if record is None:
            return ""
        label = record["status_label"] or "-"
        if record["has_permit"]:
            label += " (Izin disetujui)"
        elif record["late_minutes"]:
            label += " (Tanpa izin)"
        return label

    def _export_time_text(record):
        if record is None:
            return "-"
        recorded_at = datetime.fromisoformat(record["recorded_at"])
        if recorded_at.tzinfo is None:
            recorded_at = recorded_at.replace(tzinfo=JAKARTA)
        return recorded_at.astimezone(JAKARTA).strftime("%H:%M")

    def _safe_export_component(value):
        sanitized = re.sub(r'[\\/:*?"<>|]+', "_", str(value)).strip(" .")
        return sanitized or "Tidak diketahui"

    def _monthly_daily_records(rows):
        grouped = {}
        for row in rows:
            key = (row["user_id"], row["attendance_date"])
            daily = grouped.setdefault(
                key,
                {
                    "user_id": row["user_id"],
                    "employee_name": row["employee_name"],
                    "email": row["email"],
                    "unit_name": row["unit_name"] or row["office"] or "-",
                    "attendance_date": row["attendance_date"],
                    "check_in": None,
                    "check_out": None,
                },
            )
            daily["check_in" if row["type"] == "CHECK_IN" else "check_out"] = row
        return list(grouped.values())

    def _monthly_docx_bytes(month, daily_records, unit_label, employee_label=None):
        document = Document()
        section = document.sections[0]
        section.orientation = WD_ORIENT.LANDSCAPE
        section.page_width, section.page_height = (
            section.page_height,
            section.page_width,
        )
        section.left_margin = Inches(0.45)
        section.right_margin = Inches(0.45)
        document.add_heading(f"Rekap Absensi Bulanan {month}", level=0)
        document.add_paragraph(f"Periode: {month} | Unit: {unit_label}")
        if employee_label:
            document.add_paragraph(f"Pegawai: {employee_label}")

        table = document.add_table(rows=1, cols=8)
        table.style = "Table Grid"
        headings = [
            "Nama Pegawai",
            "Unit",
            "Tanggal",
            "Jam Masuk",
            "Jam Pulang",
            "Keterlambatan",
            "Keterangan",
            "Validitas",
        ]
        for cell, heading in zip(table.rows[0].cells, headings):
            cell.text = heading

        for daily in daily_records:
            check_in = daily["check_in"]
            check_out = daily["check_out"]
            late_minutes = check_in["late_minutes"] if check_in else None
            delay = (
                "-"
                if check_in is None
                else f"{late_minutes} menit"
                if late_minutes
                else "0 menit"
            )
            notes = [
                note
                for note in (
                    _export_status_text(check_in),
                    _export_status_text(check_out),
                )
                if note
            ]
            validity = "VALID" if check_in is not None or check_out is not None else "-"
            cells = table.add_row().cells
            values = [
                f"{daily['employee_name']}\n{daily['email']}",
                daily["unit_name"],
                daily["attendance_date"],
                _export_time_text(check_in),
                _export_time_text(check_out),
                delay,
                "; ".join(notes) or "-",
                validity,
            ]
            for cell, value in zip(cells, values):
                cell.text = str(value)
                for paragraph in cell.paragraphs:
                    for run in paragraph.runs:
                        run.font.size = Pt(8)

        if not daily_records:
            document.add_paragraph("Tidak ada data absensi untuk filter ini.")
        output = io.BytesIO()
        document.save(output)
        return output.getvalue()

    @app.get("/api/admin/rekap-bulanan/export")
    @require_auth
    def export_monthly_attendance_docx():
        if g.current_user["role"] != "admin":
            return error("Hanya admin yang dapat mengunduh rekap bulanan.", 403)
        month, rows, validation_error = monthly_export_records()
        if validation_error is not None:
            return validation_error

        unit_filter = request.args.get("unitCode", "").strip()
        unit_label = (
            LOKASI_UNIT[unit_filter]["nama"]
            if unit_filter in LOKASI_UNIT
            else "Semua unit"
        )
        output = io.BytesIO(
            _monthly_docx_bytes(month, _monthly_daily_records(rows), unit_label)
        )
        return send_file(
            output,
            mimetype="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            as_attachment=True,
            download_name=f"rekap_absensi_{month}.docx",
        )

    @app.get("/api/admin/rekap-bulanan/zip-docx")
    @require_auth
    def export_monthly_employee_docx_zip():
        if g.current_user["role"] != "admin":
            return error("Hanya admin yang dapat mengunduh rekap bulanan.", 403)
        month, rows, validation_error = monthly_export_records()
        if validation_error is not None:
            return validation_error
        if not rows:
            return error("Tidak ada data absensi untuk bulan dan filter tersebut.", 404)

        unit_filter = request.args.get("unitCode", "").strip()
        unit_label = (
            LOKASI_UNIT[unit_filter]["nama"]
            if unit_filter in LOKASI_UNIT
            else "Semua unit"
        )
        employees = {}
        for daily in _monthly_daily_records(rows):
            employees.setdefault(daily["user_id"], []).append(daily)

        output = io.BytesIO()
        with zipfile.ZipFile(
            output, mode="w", compression=zipfile.ZIP_DEFLATED
        ) as archive:
            for daily_records in employees.values():
                employee = daily_records[0]
                employee_label = f"{employee['employee_name']} - {employee['email']}"
                document = _monthly_docx_bytes(
                    month,
                    daily_records,
                    employee["unit_name"],
                    employee_label,
                )
                archive_path = (
                    f"{_safe_export_component(employee['unit_name'])}/"
                    f"{_safe_export_component(employee_label)}/"
                    f"rekap_absensi_{month}.docx"
                )
                archive.writestr(archive_path, document)

        output.seek(0)
        return send_file(
            output,
            mimetype="application/zip",
            as_attachment=True,
            download_name=f"rekap_absensi_per_pegawai_{month}.zip",
        )

    @app.get("/api/admin/rekap-bulanan/zip-foto")
    @require_auth
    def export_monthly_attendance_photos():
        if g.current_user["role"] != "admin":
            return error("Hanya admin yang dapat mengunduh foto absensi.", 403)
        month, rows, validation_error = monthly_export_records()
        if validation_error is not None:
            return validation_error

        output = io.BytesIO()
        photo_count = 0
        photo_directory = Path(app.config["PHOTO_STORAGE_DIR"]).resolve()
        with zipfile.ZipFile(output, mode="w", compression=zipfile.ZIP_DEFLATED) as archive:
            for row in rows:
                photo_filename = row["photo_path"]
                if photo_filename:
                    photo_path = (photo_directory / photo_filename).resolve()
                    if (
                        Path(photo_filename).name != photo_filename
                        or photo_path.parent != photo_directory
                    ):
                        return error("Path foto absensi tidak valid.", 500)
                    if not photo_path.is_file():
                        return error(
                            f"File foto absensi {row['id']} tidak ditemukan.",
                            404,
                        )
                    photo_bytes = photo_path.read_bytes()
                    extension = photo_path.suffix.lower() or ".png"
                else:
                    image_data = row["image_data"]
                    if not isinstance(image_data, str) or "," not in image_data:
                        return error(
                            f"Data foto absensi {row['id']} tidak valid.",
                            500,
                        )
                    mime_type, encoded = image_data.split(",", 1)
                    try:
                        photo_bytes = base64.b64decode(encoded, validate=True)
                    except (binascii.Error, ValueError):
                        return error(
                            f"Data foto absensi {row['id']} tidak valid.",
                            500,
                        )
                    extension = ".jpg" if "image/jpeg" in mime_type else ".png"

                unit_folder = _safe_export_component(
                    row["unit_name"] or row["office"]
                )
                employee_folder = _safe_export_component(
                    f"{row['employee_name']} - {row['email']}"
                )
                attendance_type = (
                    "MASUK" if row["type"] == "CHECK_IN" else "PULANG"
                )
                archive_name = (
                    f"{unit_folder}/{employee_folder}/"
                    f"{row['attendance_date']}_{attendance_type}{extension}"
                )
                archive.writestr(archive_name, photo_bytes)
                photo_count += 1

        if photo_count == 0:
            return error("Tidak ada foto absensi pada bulan dan filter tersebut.", 404)
        output.seek(0)
        return send_file(
            output,
            mimetype="application/zip",
            as_attachment=True,
            download_name=f"foto_absensi_{month}.zip",
        )

    @app.get("/api/attendance/records")
    @require_auth
    def list_attendance_records():
        query = """
            SELECT attendance_records.*, users.name AS employee_name,
                   users.email, users.office, units.name AS unit_name
            FROM attendance_records
            JOIN users ON users.id = attendance_records.user_id
            LEFT JOIN units ON units.code = users.unit_code
            WHERE 1 = 1
        """
        params = []
        if g.current_user["role"] != "admin":
            query += " AND attendance_records.user_id = ?"
            params.append(g.current_user["id"])
        else:
            employee_id = request.args.get("employeeId")
            if employee_id:
                query += " AND attendance_records.user_id = ?"
                params.append(employee_id)
        date = request.args.get("date")
        if date:
            try:
                datetime.strptime(date, "%Y-%m-%d")
            except ValueError:
                return error("Tanggal harus berformat YYYY-MM-DD.", 400)
            query += " AND attendance_records.attendance_date = ?"
            params.append(date)
        query += " ORDER BY attendance_records.recorded_at DESC LIMIT 5000"
        rows = g.db.execute(query, params).fetchall()
        include_images = request.args.get("includeImages") == "true"
        return jsonify(
            {
                "records": [
                    {
                        "id": row["id"],
                        "employeeId": row["user_id"],
                        "employeeName": row["employee_name"],
                        "email": row["email"],
                        "office": row["office"],
                        "unitName": row["unit_name"] or row["office"],
                        "date": row["attendance_date"],
                        "type": row["type"],
                        "recordedAt": row["recorded_at"],
                        "latitude": row["latitude"],
                        "longitude": row["longitude"],
                        "accuracy": row["accuracy"],
                        "altitude": row["altitude"],
                        "heading": row["heading"],
                        "address": row["address"],
                        "imageData": row["image_data"] if include_images else None,
                        "hasPermit": bool(row["has_permit"]),
                        "lateMinutes": row["late_minutes"],
                        "earlyLeaveMinutes": row["early_leave_minutes"],
                        "statusCode": row["status_code"],
                        "statusLabel": row["status_label"],
                        "validity": "VALID",
                        "photoPath": row["photo_path"],
                    }
                    for row in rows
                ]
            }
        )

    @app.get("/api/attendance/records/<int:record_id>/photo")
    @require_auth
    def get_attendance_photo(record_id):
        row = g.db.execute(
            "SELECT user_id, image_data FROM attendance_records WHERE id = ?",
            (record_id,),
        ).fetchone()
        if row is None:
            return error("Foto absensi tidak ditemukan.", 404)
        if (
            g.current_user["role"] != "admin"
            and row["user_id"] != g.current_user["id"]
        ):
            return error("Akses ke foto absensi ditolak.", 403)
        return jsonify({"imageData": row["image_data"]})

    @app.delete("/api/attendance/records/<int:record_id>")
    @require_auth
    def delete_attendance_record(record_id):
        if g.current_user["role"] != "pegawai":
            return error("Hanya pegawai yang dapat menghapus absensinya sendiri.", 403)

        row = g.db.execute(
            """
            SELECT user_id, attendance_date, type, photo_path
            FROM attendance_records WHERE id = ?
            """,
            (record_id,),
        ).fetchone()
        if row is None:
            return error("Riwayat absensi tidak ditemukan.", 404)
        if row["user_id"] != g.current_user["id"]:
            return error("Anda hanya dapat menghapus absensi milik sendiri.", 403)

        user_id = g.current_user["id"]
        attendance_date = row["attendance_date"]
        if row["type"] == "CHECK_IN":
            records_to_delete = g.db.execute(
                """
                SELECT photo_path FROM attendance_records
                WHERE user_id = ? AND attendance_date = ?
                """,
                (user_id, attendance_date),
            ).fetchall()
            g.db.execute(
                """
                DELETE FROM location_traces
                WHERE user_id = ? AND substr(recorded_at, 1, 10) = ?
                """,
                (user_id, attendance_date),
            )
            g.db.execute(
                """
                DELETE FROM attendance_sessions
                WHERE user_id = ? AND attendance_date = ?
                """,
                (user_id, attendance_date),
            )
            g.db.execute(
                """
                DELETE FROM attendance_records
                WHERE user_id = ? AND attendance_date = ?
                """,
                (user_id, attendance_date),
            )
        else:
            session = g.db.execute(
                """
                SELECT 1 FROM attendance_sessions
                WHERE user_id = ? AND attendance_date = ?
                """,
                (user_id, attendance_date),
            ).fetchone()
            if session is None:
                return error("Sesi kerja absensi ini tidak ditemukan.", 409)
            g.db.execute(
                """
                UPDATE attendance_sessions SET check_out_at = NULL
                WHERE user_id = ? AND attendance_date = ?
                """,
                (user_id, attendance_date),
            )

            records_to_delete = [row]
            g.db.execute(
                "DELETE FROM attendance_records WHERE id = ? AND user_id = ?",
                (record_id, user_id),
            )
        g.db.commit()

        photo_deleted = True
        warnings = []
        photo_directory = Path(app.config["PHOTO_STORAGE_DIR"]).resolve()
        for deleted_record in records_to_delete:
            photo_filename = deleted_record["photo_path"]
            if not photo_filename:
                continue
            photo_path = (photo_directory / photo_filename).resolve()
            if (
                Path(photo_filename).name != photo_filename
                or photo_path.parent != photo_directory
            ):
                photo_deleted = False
                warnings.append("Lokasi file foto tidak valid.")
            else:
                try:
                    photo_path.unlink(missing_ok=True)
                except OSError:
                    app.logger.exception(
                        "Could not delete attendance photo for record %s",
                        record_id,
                    )
                    photo_deleted = False
                    warnings.append("File foto gagal dibersihkan.")

        return jsonify(
            {
                "status": "success",
                "photoDeleted": photo_deleted,
                "deletedRecords": len(records_to_delete),
                "warning": (
                    "Data absensi terhapus, tetapi " + " ".join(warnings)
                    if warnings
                    else None
                ),
            }
        )

    @app.post("/api/absensi")
    @app.post("/api/attendance/records")
    @require_auth
    def create_attendance_record():
        if g.current_user["role"] != "pegawai":
            return error("Hanya akun pegawai yang dapat melakukan absensi.", 403)
        data = request_payload()
        attendance_type = data.get("type")
        if attendance_type not in {"CHECK_IN", "CHECK_OUT"}:
            return error("Jenis absensi tidak valid.", 400)
        try:
            recorded_at = datetime.fromisoformat(
                str(data.get("recordedAt", "")).replace("Z", "+00:00")
            )
            if recorded_at.tzinfo is None:
                recorded_at = recorded_at.replace(tzinfo=JAKARTA)
            recorded_at = recorded_at.astimezone(JAKARTA)
            latitude = float(data["latitude"])
            longitude = float(data["longitude"])
            accuracy = float(data["accuracy"])
            altitude = float(data.get("altitude", 0))
            heading_value = data.get("heading")
            heading = None if heading_value is None else float(heading_value)
            address = data.get("address", "")
            image_data = data["imageData"]
            image_mime_type, image_bytes = _decode_data_url(
                image_data,
                {"image/jpeg", "image/png"},
                4 * 1024 * 1024,
            )
        except (KeyError, TypeError, ValueError) as exc:
            return error(f"Data absensi tidak lengkap atau tidak valid: {exc}", 400)
        if not isinstance(address, str):
            return error("Keterangan alamat lokasi tidak valid.", 400)
        numeric_values = [latitude, longitude, accuracy, altitude]
        if heading is not None:
            numeric_values.append(heading)
        if not all(math.isfinite(value) for value in numeric_values):
            return error("Data lokasi harus berupa angka valid.", 400)
        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            return error("Koordinat di luar rentang yang valid.", 400)
        if accuracy < 0 or accuracy > 10000:
            return error("Akurasi lokasi tidak valid.", 400)
        if accuracy > MAX_LOCATION_ACCURACY_METERS:
            return error(
                "Absensi NON VALID: akurasi GPS harus 300 meter atau lebih baik.",
                403,
                "location_accuracy",
            )
        unit_code = g.current_user["unit_code"]
        unit = g.db.execute(
            "SELECT latitude, longitude, radius FROM units WHERE code = ?",
            (unit_code,),
        ).fetchone()
        if unit is None:
            return error(
                "Akun belum memiliki unit penugasan yang valid.",
                403,
                "unit_unassigned",
            )
        distance = _haversine_meters(
            latitude,
            longitude,
            unit["latitude"],
            unit["longitude"],
        )
        if distance > unit["radius"]:
            return error(
                f"Absensi NON VALID: jarak {distance:.1f} meter dari "
                f"{g.current_user['office']} melebihi radius 100 meter.",
                403,
                "outside_geofence",
            )

        now = _utc_now().astimezone(JAKARTA)
        attendance_date = now.date().isoformat()
        if recorded_at.date().isoformat() != attendance_date:
            return error("Tanggal absensi harus tanggal hari ini.", 403)
        if recorded_at > now + timedelta(minutes=5):
            return error("Waktu absensi berada di masa depan.", 400)
        if recorded_at < now - timedelta(minutes=15):
            return error("Foto absensi sudah terlalu lama.", 400)

        session = g.db.execute(
            """
            SELECT check_in_at, check_out_at FROM attendance_sessions
            WHERE user_id = ? AND attendance_date = ?
            """,
            (g.current_user["id"], attendance_date),
        ).fetchone()
        if attendance_type == "CHECK_IN" and session is not None:
            return error("Check In hari ini sudah tercatat.", 409)
        if attendance_type == "CHECK_OUT" and (
            session is None or session["check_out_at"] is not None
        ):
            return error("Lakukan Check In sebelum Check Out.", 409)

        approved_leave = g.db.execute(
            """
            SELECT 1 FROM leave_requests
            WHERE user_id = ? AND status = 'APPROVED'
              AND start_date <= ? AND end_date >= ?
            LIMIT 1
            """,
            (g.current_user["id"], attendance_date, attendance_date),
        ).fetchone()
        has_permit = approved_leave is not None
        minutes = recorded_at.hour * 60 + recorded_at.minute
        late_minutes = None
        early_leave_minutes = None
        if attendance_type == "CHECK_IN":
            if minutes <= 7 * 60 + 30:
                status_label = "Tepat Waktu"
            else:
                late_minutes = minutes - (7 * 60 + 30)
                status_label = f"Terlambat {late_minutes} menit"
        elif minutes >= 16 * 60 + 30:
            status_label = "Sesuai Jam Pulang"
            status_code = 12
        else:
            early_leave_minutes = 16 * 60 + 30 - minutes
            status_label = f"Pulang Lebih Awal {early_leave_minutes} menit"
            status_code = 13
        if attendance_type == "CHECK_IN":
            status_code = 10 if minutes <= 7 * 60 + 30 else 11

        extension = "jpg" if image_mime_type == "image/jpeg" else "png"
        photo_directory = Path(app.config["PHOTO_STORAGE_DIR"])
        photo_directory.mkdir(parents=True, exist_ok=True)
        photo_filename = (
            f"{attendance_date}_{g.current_user['id']}_"
            f"{attendance_type.lower()}_{secrets.token_hex(8)}.{extension}"
        )
        photo_path = photo_directory / photo_filename
        photo_path.write_bytes(image_bytes)

        try:
            if attendance_type == "CHECK_IN":
                g.db.execute(
                    """
                    INSERT INTO attendance_sessions
                        (user_id, attendance_date, check_in_at)
                    VALUES (?, ?, ?)
                    """,
                    (
                        g.current_user["id"],
                        attendance_date,
                        recorded_at.isoformat(),
                    ),
                )
            else:
                g.db.execute(
                    """
                    UPDATE attendance_sessions SET check_out_at = ?
                    WHERE user_id = ? AND attendance_date = ?
                    """,
                    (
                        recorded_at.isoformat(),
                        g.current_user["id"],
                        attendance_date,
                    ),
                )
            cursor = g.db.execute(
                """
                INSERT INTO attendance_records (
                    user_id, attendance_date, type, recorded_at, latitude,
                    longitude, accuracy, altitude, heading, address, image_data,
                    has_permit, late_minutes, early_leave_minutes, status_code,
                    status_label, photo_path
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    g.current_user["id"],
                    attendance_date,
                    attendance_type,
                    recorded_at.isoformat(),
                    latitude,
                    longitude,
                    accuracy,
                    altitude,
                    heading,
                    address.strip(),
                    image_data,
                    int(has_permit),
                    late_minutes,
                    early_leave_minutes,
                    status_code,
                    status_label,
                    photo_filename,
                ),
            )
            g.db.commit()
        except sqlite3.IntegrityError:
            g.db.rollback()
            photo_path.unlink()
            return error("Absensi hari ini sudah tercatat.", 409)
        return jsonify(
            {
                "status": "success",
                "validity": "VALID",
                "id": cursor.lastrowid,
                "date": attendance_date,
                "type": attendance_type,
                "recordedAt": recorded_at.isoformat(),
                "statusCode": status_code,
                "distanceMeters": round(distance, 1),
                "unitCode": unit_code,
                "photoPath": photo_filename,
                "hasPermit": has_permit,
                "lateMinutes": late_minutes,
                "earlyLeaveMinutes": early_leave_minutes,
                "statusLabel": status_label,
            }
        ), 201

    @app.get("/api/leave-requests")
    @require_auth
    def list_leave_requests():
        query = """
            SELECT leave_requests.*, users.name AS employee_name,
                   users.email, users.office
            FROM leave_requests
            JOIN users ON users.id = leave_requests.user_id
        """
        params = []
        if g.current_user["role"] != "admin":
            query += " WHERE leave_requests.user_id = ?"
            params.append(g.current_user["id"])
        else:
            status = request.args.get("status", "").upper()
            if status:
                if status not in {"PENDING", "APPROVED", "REJECTED"}:
                    return error("Filter status pengajuan tidak valid.", 400)
                query += " WHERE leave_requests.status = ?"
                params.append(status)
        query += " ORDER BY leave_requests.created_at DESC LIMIT 2000"
        rows = g.db.execute(query, params).fetchall()
        return jsonify(
            {
                "requests": [
                    {
                        "id": row["id"],
                        "employeeId": row["user_id"],
                        "employeeName": row["employee_name"],
                        "email": row["email"],
                        "office": row["office"],
                        "reason": row["reason"],
                        "details": row["details"],
                        "startDate": row["start_date"],
                        "endDate": row["end_date"],
                        "createdAt": row["created_at"],
                        "attachmentName": row["attachment_name"],
                        "attachmentMimeType": row["attachment_mime_type"],
                        "attachmentData": row["attachment_data"],
                        "status": row["status"],
                    }
                    for row in rows
                ]
            }
        )

    @app.post("/api/leave-requests")
    @require_auth
    def create_leave_request():
        if g.current_user["role"] != "pegawai":
            return error("Hanya akun pegawai yang dapat mengajukan izin.", 403)
        data = request_payload()
        reason = data.get("reason", "")
        details = data.get("details", "")
        try:
            start_date = datetime.strptime(data["startDate"], "%Y-%m-%d").date()
            end_date = datetime.strptime(data["endDate"], "%Y-%m-%d").date()
        except (KeyError, TypeError, ValueError):
            return error("Tanggal pengajuan tidak valid.", 400)
        if not isinstance(reason, str) or not reason.strip():
            return error("Alasan izin wajib diisi.", 400)
        if not isinstance(details, str):
            return error("Keterangan izin tidak valid.", 400)
        if end_date < start_date:
            return error("Tanggal selesai tidak boleh sebelum tanggal mulai.", 400)
        attachment_data = data.get("attachmentData")
        attachment_name = data.get("attachmentName")
        attachment_mime_type = data.get("attachmentMimeType")
        if attachment_data is not None:
            try:
                decoded_mime_type, _ = _decode_data_url(
                    attachment_data,
                    {"application/pdf", "image/jpeg", "image/png"},
                    2 * 1024 * 1024,
                )
            except ValueError as exc:
                return error(str(exc), 400)
            if decoded_mime_type != attachment_mime_type:
                return error("Jenis lampiran tidak sesuai.", 400)
            if not isinstance(attachment_name, str) or not attachment_name.strip():
                return error("Nama lampiran wajib diisi.", 400)
        cursor = g.db.execute(
            """
            INSERT INTO leave_requests (
                user_id, reason, details, start_date, end_date, created_at,
                attachment_name, attachment_mime_type, attachment_data
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                g.current_user["id"],
                reason.strip(),
                details.strip(),
                start_date.isoformat(),
                end_date.isoformat(),
                _utc_now().astimezone(JAKARTA).isoformat(),
                attachment_name,
                attachment_mime_type,
                attachment_data,
            ),
        )
        g.db.commit()
        return jsonify({"id": cursor.lastrowid, "status": "PENDING"}), 201

    @app.patch("/api/admin/leave-requests/<int:request_id>")
    @require_admin
    def update_leave_request(request_id):
        status = str(request_payload().get("status", "")).upper()
        if status not in {"APPROVED", "REJECTED"}:
            return error("Status pengajuan tidak valid.", 400)
        cursor = g.db.execute(
            "UPDATE leave_requests SET status = ? WHERE id = ?",
            (status, request_id),
        )
        g.db.commit()
        if cursor.rowcount == 0:
            return error("Pengajuan izin tidak ditemukan.", 404)
        return jsonify({"id": request_id, "status": status})

    @app.get("/api/admin/employees")
    @require_admin
    def list_employees():
        status = request.args.get("status", "ACTIVE").upper()
        if status not in {"PENDING", "ACTIVE", "REJECTED", "INACTIVE"}:
            return error("Filter status tidak valid.", 400)
        rows = g.db.execute(
            """
            SELECT * FROM users
            WHERE role = 'pegawai' AND status = ?
            ORDER BY name COLLATE NOCASE
            """,
            (status,),
        ).fetchall()
        return jsonify({"employees": [_serialize_user(row) for row in rows]})

    @app.post("/api/admin/employees")
    @require_admin
    def create_employee():
        data = request_payload()
        user, failure = create_account(
            data.get("name", ""),
            data.get("employeeId", data.get("email", "")),
            data.get("office", ""),
            data.get("unitCode", ""),
            data.get("password", ""),
            "pegawai",
            "ACTIVE",
        )
        if failure:
            return error(*failure)
        return jsonify({"user": user}), 201

    @app.patch("/api/admin/employees/<int:user_id>")
    @require_admin
    def update_employee(user_id):
        data = request_payload()
        updates = {}
        for field, column, label in (
            ("name", "name", "Nama"),
            ("office", "office", "Kantor Kas"),
            ("unitCode", "unit_code", "Unit penugasan"),
        ):
            if field in data:
                value = data[field]
                if not isinstance(value, str) or not value.strip():
                    return error(f"{label} wajib diisi.", 400)
                updates[column] = value.strip()
        if "employeeId" in data:
            employee_id = data["employeeId"]
            if not isinstance(employee_id, str) or not employee_id.strip():
                return error("ID Pegawai wajib diisi.", 400)
            updates["email"] = employee_id.strip()
        elif "email" in data:
            email = data["email"]
            if not isinstance(email, str):
                return error("Format email tidak valid.", 400)
            email = email.strip().lower()
            if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email):
                return error("Format email tidak valid.", 400)
            updates["email"] = email
        if "unitCode" in data:
            unit_code = data["unitCode"]
            if not isinstance(unit_code, str) or unit_code not in LOKASI_UNIT:
                return error("Unit penugasan pegawai tidak valid.", 400)
            updates["unit_code"] = unit_code
        if "office" in updates:
            matching_unit = next(
                (
                    code
                    for code, unit in LOKASI_UNIT.items()
                    if unit["nama"] == updates["office"]
                ),
                None,
            )
            if matching_unit is None:
                return error("Kantor harus sesuai dengan unit penugasan.", 400)
            if (
                "unit_code" in updates
                and updates["unit_code"] != matching_unit
            ):
                return error("Kantor dan unit penugasan tidak sesuai.", 400)
            updates["unit_code"] = matching_unit
            updates["office"] = LOKASI_UNIT[matching_unit]["nama"]
        if "unit_code" in updates and updates["unit_code"] not in LOKASI_UNIT:
            return error("Unit penugasan pegawai tidak valid.", 400)
        if "unit_code" in updates and "office" not in updates:
            updates["office"] = LOKASI_UNIT[updates["unit_code"]]["nama"]
        if updates.get("status") == "ACTIVE":
            current_unit = updates.get("unit_code")
            if current_unit is None:
                current = g.db.execute(
                    "SELECT unit_code FROM users WHERE id = ? AND role = 'pegawai'",
                    (user_id,),
                ).fetchone()
                current_unit = current["unit_code"] if current else None
            if current_unit not in LOKASI_UNIT:
                return error(
                    "Pilih unit penugasan sebelum mengaktifkan akun pegawai.",
                    400,
                    "unit_unassigned",
                )
        if "status" in data:
            status = data["status"]
            if not isinstance(status, str) or status.upper() not in {
                "ACTIVE",
                "REJECTED",
                "INACTIVE",
            }:
                return error("Status akun tidak valid.", 400)
            updates["status"] = status.upper()
        if not updates:
            return error("Tidak ada data akun yang diperbarui.", 400)

        assignments = ", ".join(f"{column} = ?" for column in updates)
        try:
            cursor = g.db.execute(
                f"UPDATE users SET {assignments} WHERE id = ? AND role = 'pegawai'",
                (*updates.values(), user_id),
            )
            g.db.commit()
        except sqlite3.IntegrityError:
            g.db.rollback()
            return error("Email sudah digunakan oleh akun lain.", 409)
        if cursor.rowcount == 0:
            return error("Akun pegawai tidak ditemukan.", 404)
        return jsonify({"id": user_id, **updates})

    @app.post("/api/location-traces")
    @require_auth
    def insert_location_trace():
        if g.current_user["role"] != "pegawai":
            return error("Hanya akun pegawai yang dapat mengirim lokasi.", 403)
        data = request_payload()
        try:
            recorded_at = datetime.fromisoformat(
                str(data.get("recordedAt", "")).replace("Z", "+00:00")
            )
            if recorded_at.tzinfo is None:
                recorded_at = recorded_at.replace(tzinfo=JAKARTA)
            recorded_at = recorded_at.astimezone(JAKARTA)
            latitude = float(data["latitude"])
            longitude = float(data["longitude"])
            accuracy = float(data["accuracy"])
        except (KeyError, TypeError, ValueError):
            return error("Data lokasi tidak lengkap atau tidak valid.", 400)
        address = data.get("address", "")
        if not isinstance(address, str):
            return error("Keterangan alamat lokasi tidak valid.", 400)

        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            return error("Koordinat di luar rentang yang valid.", 400)
        if not all(math.isfinite(value) for value in (latitude, longitude, accuracy)):
            return error("Koordinat dan akurasi harus berupa angka valid.", 400)
        if accuracy < 0 or accuracy > 10000:
            return error("Akurasi lokasi tidak valid.", 400)
        if (recorded_at.hour, recorded_at.minute) < WORK_START or (
            recorded_at.hour,
            recorded_at.minute,
        ) >= WORK_END:
            return error("Perekaman lokasi hanya diizinkan pukul 07:30-16:30.", 403)
        if recorded_at > _utc_now().astimezone(JAKARTA) + timedelta(minutes=5):
            return error("Waktu lokasi berada di masa depan.", 400)
        now = _utc_now().astimezone(JAKARTA)
        if recorded_at < now - timedelta(minutes=15):
            return error("Rekaman lokasi sudah terlalu lama untuk diterima.", 400)
        session = g.db.execute(
            """
            SELECT check_out_at FROM attendance_sessions
            WHERE user_id = ? AND attendance_date = ?
            """,
            (g.current_user["id"], now.date().isoformat()),
        ).fetchone()
        if session is None or session["check_out_at"] is not None:
            return error("Lokasi hanya diterima selama sesi kerja aktif.", 403)
        if recorded_at.date() != now.date():
            return error("Tanggal rekaman tidak sesuai dengan sesi kerja.", 403)

        last_row = g.db.execute(
            """
            SELECT recorded_at FROM location_traces
            WHERE user_id = ? AND substr(recorded_at, 1, 10) = ?
            ORDER BY recorded_at DESC LIMIT 1
            """,
            (g.current_user["id"], recorded_at.date().isoformat()),
        ).fetchone()
        if last_row is not None:
            last_recorded_at = datetime.fromisoformat(last_row["recorded_at"])
            if recorded_at - last_recorded_at < timedelta(minutes=9):
                return error("Lokasi sudah direkam dalam 9 menit terakhir.", 429)

        cursor = g.db.execute(
            """
            INSERT INTO location_traces
                (user_id, recorded_at, latitude, longitude, accuracy, address)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            (
                g.current_user["id"],
                recorded_at.isoformat(),
                latitude,
                longitude,
                accuracy,
                address.strip(),
            ),
        )
        g.db.commit()
        return jsonify({"id": cursor.lastrowid}), 201

    @app.get("/api/admin/location-traces")
    @require_admin
    def list_location_traces():
        date = request.args.get("date", "")
        try:
            datetime.strptime(date, "%Y-%m-%d")
        except ValueError:
            return error("Tanggal harus berformat YYYY-MM-DD.", 400)
        employee_id = request.args.get("employeeId")
        query = """
            SELECT location_traces.id, location_traces.user_id AS employee_id,
                   users.name AS employee_name, users.email,
                   users.office, location_traces.recorded_at,
                   location_traces.latitude, location_traces.longitude,
                   location_traces.accuracy, location_traces.address
            FROM location_traces
            JOIN users ON users.id = location_traces.user_id
            WHERE substr(location_traces.recorded_at, 1, 10) = ?
        """
        params = [date]
        if employee_id:
            query += " AND location_traces.user_id = ?"
            params.append(employee_id)
        query += " ORDER BY location_traces.recorded_at DESC LIMIT 5000"
        rows = g.db.execute(query, params).fetchall()
        return jsonify(
            {
                "traces": [
                    {
                        "id": row["id"],
                        "employeeId": row["employee_id"],
                        "employeeName": row["employee_name"],
                        "email": row["email"],
                        "office": row["office"],
                        "recordedAt": row["recorded_at"],
                        "latitude": row["latitude"],
                        "longitude": row["longitude"],
                        "accuracy": row["accuracy"],
                        "address": row["address"],
                    }
                    for row in rows
                ]
            }
        )

    @app.get("/")
    def web_app():
        return send_from_directory(SITE_DIR, "index.html")

    @app.get("/assets/<path:filename>")
    def web_asset(filename):
        return send_from_directory(SITE_DIR, f"assets/{filename}")

    @app.get("/<path:filename>")
    def web_file(filename):
        return send_from_directory(SITE_DIR, filename)

    return app


app = create_app()

if __name__ == "__main__":
    app.run(
        host=os.getenv("HOST", "0.0.0.0"),
        port=int(os.getenv("PORT", "5000")),
        debug=os.getenv("FLASK_DEBUG", "false").lower() == "true",
    )
