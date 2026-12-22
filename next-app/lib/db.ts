import { Pool } from "pg";

declare global {
  // eslint-disable-next-line no-var
  var attendancePool: Pool | undefined;
  // eslint-disable-next-line no-var
  var attendanceSchema: Promise<void> | undefined;
}

export const pool =
  globalThis.attendancePool ??
  new Pool({
    connectionString: process.env.DATABASE_URL,
    max: 10,
    connectionTimeoutMillis: 10_000,
    idleTimeoutMillis: 30_000,
    ssl:
      process.env.PGSSL === "true"
        ? { rejectUnauthorized: true }
        : undefined,
  });

pool.on("error", (error: Error) => {
  console.error("Unexpected PostgreSQL pool error:", error);
});

if (process.env.NODE_ENV !== "production") {
  globalThis.attendancePool = pool;
}

const schema = `
  CREATE TABLE IF NOT EXISTS users (
    id BIGSERIAL PRIMARY KEY,
    name TEXT NOT NULL,
    email TEXT NOT NULL UNIQUE,
    office TEXT NOT NULL,
    password_hash TEXT NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('admin', 'pegawai')),
    status TEXT NOT NULL CHECK (status IN ('PENDING', 'ACTIVE', 'REJECTED', 'INACTIVE')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
  );

  CREATE TABLE IF NOT EXISTS units (
    code TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    radius DOUBLE PRECISION NOT NULL CHECK (radius > 0)
  );

  INSERT INTO units (code, name, latitude, longitude, radius)
  VALUES
    ('PUSAT', 'Kantor Pusat Operasional', -6.754660, 111.035130, 100.0),
    ('JAKEN', 'Kas Jaken', -6.773000, 111.226920, 100.0),
    ('PURI', 'Kas Puri', -6.747130, 111.028010, 100.0),
    ('TAMBAKROMO', 'Kas Tambakromo', -6.874820, 111.046190, 100.0),
    ('MARGOYOSO', 'Kas Margoyoso', -6.610861, 111.053528, 100.0),
    ('JAKENAN', 'Kas Jakenan', -6.761639, 111.165194, 100.0),
    ('WINONG', 'Kas Winong', -6.803266, 111.102280, 100.0),
    ('DUKUHSETI', 'Kas Dukuh Seti', -6.466325, 111.036247, 100.0),
    ('SUKOLILO', 'Kas Sukolilo', -6.933317, 110.917274, 100.0),
    ('GUNUNGWUNGKAL', 'Kas Gunungwungkal', -6.566654, 110.986397, 100.0),
    ('BATANGAN', 'Kas Batangan', -6.709417, 111.230111, 100.0),
    ('PUCAKWANGI', 'Kas Pucakwangi', -6.835970, 111.171806, 100.0),
    ('JUWANA', 'Cabang Juwana', -6.719645, 111.146347, 100.0),
    ('TRANGKIL', 'Kas Trangkil', -6.667648, 111.070412, 100.0),
    ('TAYU', 'Cabang Tayu', -6.539480, 111.047920, 100.0),
    ('KAYEN', 'Kas Kayen', -6.894415, 110.986061, 100.0),
    ('CLUWAK', 'Kas Cluwak', -6.522500, 110.914970, 100.0),
    ('GEMBONG', 'Kas Gembong', -6.710108, 110.944015, 100.0)
  ON CONFLICT (code) DO NOTHING;

  CREATE TABLE IF NOT EXISTS employees (
    employee_id TEXT PRIMARY KEY
      CHECK (employee_id ~ '^[0-9]+$'),
    name TEXT NOT NULL,
    department TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
  );

  -- Email hanya wajib untuk akun yang menggunakannya, seperti admin
  ALTER TABLE users
    ALTER COLUMN email DROP NOT NULL;

  -- Hubungkan akun pegawai dengan master pegawai
  ALTER TABLE users
    ADD COLUMN IF NOT EXISTS employee_id TEXT
    REFERENCES employees(employee_id)
    ON UPDATE CASCADE
    ON DELETE RESTRICT;
  
  ALTER TABLE users
    ADD COLUMN IF NOT EXISTS unit_code TEXT
    REFERENCES units(code)
    ON UPDATE CASCADE
    ON DELETE RESTRICT;

  CREATE INDEX IF NOT EXISTS idx_users_unit_code
    ON users(unit_code);

  -- Satu No. Staff hanya boleh memiliki satu akun
  CREATE UNIQUE INDEX IF NOT EXISTS idx_users_employee_id_unique
    ON users(employee_id)
    WHERE employee_id IS NOT NULL;

  -- Mempercepat pencarian berdasarkan departemen
  CREATE INDEX IF NOT EXISTS idx_employees_department
    ON employees(department);

  CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    expires_at TIMESTAMPTZ NOT NULL
  );
  CREATE TABLE IF NOT EXISTS attendance_sessions (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    attendance_date DATE NOT NULL,
    check_in_at TIMESTAMPTZ NOT NULL,
    check_out_at TIMESTAMPTZ,
    PRIMARY KEY (user_id, attendance_date)
  );
  CREATE TABLE IF NOT EXISTS attendance_records (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    attendance_date DATE NOT NULL,
    type TEXT NOT NULL CHECK (type IN ('CHECK_IN', 'CHECK_OUT')),
    recorded_at TIMESTAMPTZ NOT NULL,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    accuracy DOUBLE PRECISION NOT NULL,
    altitude DOUBLE PRECISION NOT NULL DEFAULT 0,
    heading DOUBLE PRECISION,
    address TEXT NOT NULL DEFAULT '',
    image_data TEXT NOT NULL,
    has_permit BOOLEAN NOT NULL DEFAULT FALSE,
    late_minutes INTEGER,
    early_leave_minutes INTEGER,
    status_label TEXT NOT NULL,
    UNIQUE (user_id, attendance_date, type)
  );
  CREATE TABLE IF NOT EXISTS leave_requests (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    reason TEXT NOT NULL,
    details TEXT NOT NULL DEFAULT '',
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    attachment_name TEXT,
    attachment_mime_type TEXT,
    attachment_data TEXT,
    status TEXT NOT NULL DEFAULT 'PENDING'
      CHECK (status IN ('PENDING', 'APPROVED', 'REJECTED')),
    CHECK (end_date >= start_date)
  );
  CREATE TABLE IF NOT EXISTS location_traces (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    recorded_at TIMESTAMPTZ NOT NULL,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    accuracy DOUBLE PRECISION NOT NULL,
    address TEXT NOT NULL DEFAULT ''
  );
  CREATE INDEX IF NOT EXISTS idx_sessions_user_expiry
    ON sessions(user_id, expires_at);
  CREATE INDEX IF NOT EXISTS idx_attendance_records_date
    ON attendance_records(attendance_date, user_id);
  CREATE INDEX IF NOT EXISTS idx_leave_requests_dates
    ON leave_requests(start_date, end_date, status);
  CREATE INDEX IF NOT EXISTS idx_location_traces_user_time
    ON location_traces(user_id, recorded_at);
`;
export async function ensureSchema() {
  if (!process.env.DATABASE_URL) {
    throw new Error("DATABASE_URL belum diatur.");
  }

  if (!globalThis.attendanceSchema) {
    globalThis.attendanceSchema = (async () => {
      // Jalankan pembuatan tabel dan struktur database
      await pool.query(schema);

      const email = process.env.BOOTSTRAP_ADMIN_EMAIL
        ?.trim()
        .toLowerCase();

      const password = process.env.BOOTSTRAP_ADMIN_PASSWORD;

      if (!email && !password) return;

      if (!email) {
        throw new Error(
          "BOOTSTRAP_ADMIN_EMAIL dan BOOTSTRAP_ADMIN_PASSWORD harus diisi bersama.",
        );
      }

      const emailPattern = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

      if (!emailPattern.test(email)) {
        throw new Error(
          "BOOTSTRAP_ADMIN_EMAIL bukan alamat email yang valid.",
        );
      }

      // Periksa apakah admin sudah terdaftar
      const existing = await pool.query(
        "SELECT role FROM users WHERE email = $1",
        [email],
      );

      // Jika admin sudah ada, tidak perlu memvalidasi
      // atau membuat ulang password bootstrap.
      if (existing.rowCount) {
        if (existing.rows[0].role !== "admin") {
          throw new Error(
            "Email bootstrap admin sudah dipakai akun non-admin.",
          );
        }

        return;
      }

      // Password hanya wajib valid jika admin belum ada
      if (!password) {
        throw new Error(
          "BOOTSTRAP_ADMIN_EMAIL dan BOOTSTRAP_ADMIN_PASSWORD harus diisi bersama.",
        );
      }

      const passwordPattern =
        /^(?=.*[a-z])(?=.*[A-Z])(?=.*[0-9])(?=.*[^A-Za-z0-9]).{12,128}$/;

      if (!passwordPattern.test(password)) {
        throw new Error(
          "BOOTSTRAP_ADMIN_PASSWORD harus 12-128 karakter dan berisi huruf besar, huruf kecil, angka, serta simbol.",
        );
      }

      const { hashPassword } = await import("./security");

      const passwordHash = await hashPassword(password);

      await pool.query(
        `INSERT INTO users (name, email, office, password_hash, role, status)
         VALUES ($1, $2, 'Administrasi', $3, 'admin', 'ACTIVE')
         ON CONFLICT (email) DO NOTHING`,
        [
          process.env.BOOTSTRAP_ADMIN_NAME?.trim() || "Administrator",
          email,
          passwordHash,
        ],
      );
    })().catch((error: unknown) => {
      globalThis.attendanceSchema = undefined;
      throw error;
    });
  }

  await globalThis.attendanceSchema;
}
