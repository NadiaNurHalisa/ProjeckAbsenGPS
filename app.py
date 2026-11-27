import hashlib
import math
import os
import re
import secrets
import sqlite3
from datetime import datetime, timedelta, timezone
from contextlib import contextmanager
from functools import wraps
from pathlib import Path

from flask import Flask, g, jsonify, request
from flask_cors import CORS
from werkzeug.security import check_password_hash, generate_password_hash

JAKARTA = timezone(timedelta(hours=7), name="WIB")
WORK_START = (7, 30)
WORK_END = (16, 30)
TOKEN_LIFETIME = timedelta(days=30)
PASSWORD_PATTERN = re.compile(
    r"^(?=.*[a-z])(?=.*[A-Z])(?=.*[0-9])(?=.*[^A-Za-z0-9]).{12,128}$"
)


def _utc_now():
    return datetime.now(timezone.utc)


def _serialize_user(row):
    return {
        "id": row["id"],
        "name": row["name"],
        "email": row["email"],
        "office": row["office"],
        "role": row["role"],
        "status": row["status"],
    }


def _validate_password(password):
    return isinstance(password, str) and PASSWORD_PATTERN.fullmatch(password)


def _hash_token(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def create_app(
    database_path=None,
    bootstrap_admin_email=None,
    bootstrap_admin_password=None,
):
    app = Flask(__name__)
    default_db = Path(__file__).resolve().parent / "data" / "attendance.db"
    app.config["DATABASE_PATH"] = str(database_path or os.getenv("DATABASE_PATH", default_db))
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
                CREATE TABLE IF NOT EXISTS users (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    email TEXT NOT NULL UNIQUE,
                    office TEXT NOT NULL,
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
                CREATE INDEX IF NOT EXISTS idx_location_traces_user_time
                    ON location_traces(user_id, recorded_at);
                """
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

            email = (bootstrap_admin_email or os.getenv("BOOTSTRAP_ADMIN_EMAIL", "")).strip().lower()
            password = bootstrap_admin_password or os.getenv("BOOTSTRAP_ADMIN_PASSWORD", "")
            if email and password:
                if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email):
                    raise ValueError("BOOTSTRAP_ADMIN_EMAIL must be a valid email address.")
                if not _validate_password(password):
                    raise ValueError(
                        "BOOTSTRAP_ADMIN_PASSWORD must be 12-128 characters and include "
                        "uppercase, lowercase, a number, and a symbol."
                    )
                existing = connection.execute(
                    "SELECT id, role FROM users WHERE email = ?", (email,)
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
                            email,
                            "Administrasi",
                            generate_password_hash(password, method="scrypt"),
                            _utc_now().isoformat(),
                        ),
                    )
                elif existing["role"] != "admin":
                    raise ValueError(
                        "The bootstrap admin email already belongs to a non-admin account."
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

    def create_account(name, email, office, password, role, status):
        if not all(isinstance(value, str) for value in (name, email, office, password)):
            return None, ("Data akun tidak valid.", 400)
        normalized_email = email.strip().lower()
        if not name.strip() or not normalized_email or not office.strip():
            return None, ("Nama, email, dan Kantor Kas wajib diisi.", 400)
        if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", normalized_email):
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
                    (name, email, office, password_hash, role, status, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    name.strip(),
                    normalized_email,
                    office.strip(),
                    generate_password_hash(password, method="scrypt"),
                    role,
                    status,
                    _utc_now().isoformat(),
                ),
            )
            g.db.commit()
        except sqlite3.IntegrityError:
            return None, ("Email sudah digunakan oleh akun lain.", 409)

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
            data.get("email", ""),
            data.get("office", ""),
            data.get("password", ""),
            "pegawai",
            "PENDING",
        )
        if failure:
            return error(*failure)
        return jsonify(
            {
                "message": "Pendaftaran berhasil dan menunggu persetujuan admin.",
                "user": user,
            }
        ), 201

    @app.post("/api/auth/login")
    def login():
        data = request_payload()
        email = str(data.get("email", "")).strip().lower()
        password = data.get("password", "")
        if not isinstance(password, str):
            return error("Email atau password salah.", 401, "invalid_credentials")
        row = g.db.execute("SELECT * FROM users WHERE email = ?", (email,)).fetchone()
        if row is None or not check_password_hash(row["password_hash"], password):
            return error("Email atau password salah.", 401, "invalid_credentials")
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
            data.get("email", ""),
            data.get("office", ""),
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
        status = str(data.get("status", "")).upper()
        if status not in {"ACTIVE", "REJECTED", "INACTIVE"}:
            return error("Status akun tidak valid.", 400)
        cursor = g.db.execute(
            "UPDATE users SET status = ? WHERE id = ? AND role = 'pegawai'",
            (status, user_id),
        )
        g.db.commit()
        if cursor.rowcount == 0:
            return error("Akun pegawai tidak ditemukan.", 404)
        return jsonify({"status": status})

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

    return app


app = create_app()

if __name__ == "__main__":
    app.run(
        host=os.getenv("HOST", "0.0.0.0"),
        port=int(os.getenv("PORT", "5000")),
        debug=os.getenv("FLASK_DEBUG", "false").lower() == "true",
    )
