
import { NextResponse } from "next/server";
import type { PoolClient } from "pg";
import { ensureSchema, pool } from "@/lib/db";
import {
  hashPassword,
  hashSessionToken,
  newSessionToken,
  passwordPattern,
  verifyPassword,
} from "@/lib/security";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type User = {
  id: string;
  employeeId: string | null;
  name: string;
  email: string | null;
  office: string;
  unitCode: string | null;
  role: "admin" | "pegawai";
  status: string;
};

type Session = { user: User; tokenHash: string };

class HttpError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

function json(data: unknown, status = 200, headers?: HeadersInit) {
  return NextResponse.json(data, { status, headers });
}

function fail(message: string, status = 400): never {
  throw new HttpError(message, status);
}

async function bodyOf(request: Request): Promise<Record<string, unknown>> {
  try {
    const body: unknown = await request.json();
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return fail("Format data permintaan tidak valid.");
    }
    return body as Record<string, unknown>;
  } catch (error) {
    if (error instanceof HttpError) throw error;
    return fail("Isi permintaan bukan JSON yang valid.");
  }
}

function cookieToken(request: Request) {
  const cookie = request.headers.get("cookie") ?? "";
  const item = cookie
    .split(";")
    .map((part) => part.trim())
    .find((part) => part.startsWith("absensi_session="));
  if (!item) return "";
  try {
    return decodeURIComponent(item.slice("absensi_session=".length));
  } catch {
    return "";
  }
}

async function sessionFor(request: Request): Promise<Session | null> {
  const authorization = request.headers.get("authorization") ?? "";
  const bearerMatch = authorization.match(/^Bearer\s+(.+)$/i);
  const token = bearerMatch?.[1]?.trim() || cookieToken(request);

  if (!token) return null;

  const result = await pool.query(
    `SELECT users.id, users.employee_id, users.name,
            users.email, users.office, users.unit_code,
            users.role, users.status, sessions.token_hash
     FROM sessions
     JOIN users ON users.id = sessions.user_id
     WHERE sessions.token_hash = $1
       AND sessions.expires_at > NOW()`,
    [hashSessionToken(token)],
  );

  const row = result.rows[0];

  if (!row || row.status !== "ACTIVE") return null;

  return {
    user: {
      id: String(row.id),
      employeeId: row.employee_id ?? null,
      name: row.name,
      email: row.email ?? null,
      office: row.office,
      unitCode: row.unit_code ?? null,
      role: row.role,
      status: row.status,
    },
    tokenHash: row.token_hash,
  };
}

async function requireSession(request: Request, admin = false) {
  const session = await sessionFor(request);
  if (!session) fail("Sesi login tidak valid atau sudah berakhir.", 401);
  if (admin && session.user.role !== "admin") {
    fail("Akses admin diperlukan.", 403);
  }
  return session;
}

function sessionCookie(token: string, clear = false) {
  const value = clear ? "" : encodeURIComponent(token);
  const maxAge = clear ? 0 : 30 * 24 * 60 * 60;
  const secure = process.env.NODE_ENV === "production" ? "; Secure" : "";
  return `absensi_session=${value}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${maxAge}${secure}`;
}

function validateOrigin(request: Request) {
  const origin = request.headers.get("origin");
  if (!origin) return;
  try {
    if (new URL(origin).host !== request.headers.get("host")) {
      fail("Permintaan lintas situs ditolak.", 403);
    }
  } catch {
    fail("Origin permintaan tidak valid.", 403);
  }
}

function validEmail(value: string) {
  return /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(value);
}

function validId(value: string) {
  if (!/^[1-9]\d*$/.test(value)) fail("ID data tidak valid.", 400);
  return value;
}

async function createUser(
  name: unknown,
  email: unknown,
  office: unknown,
  password: unknown,
  status: "ACTIVE" | "PENDING",
) {
  if (
    typeof name !== "string" ||
    typeof email !== "string" ||
    typeof office !== "string" ||
    typeof password !== "string" ||
    !name.trim() ||
    !office.trim()
  ) {
    fail("Nama, email, Kantor Kas, dan password wajib diisi.");
  }
  const normalizedEmail = email.trim().toLowerCase();
  if (!validEmail(normalizedEmail)) fail("Format email tidak valid.");
  if (!passwordPattern.test(password)) {
    fail(
      "Password harus 12-128 karakter dan mencakup huruf besar, huruf kecil, angka, dan simbol.",
    );
  }
  try {
    const result = await pool.query(
      `INSERT INTO users (name, email, office, password_hash, role, status)
       VALUES ($1, $2, $3, $4, 'pegawai', $5)
       RETURNING id, name, email, office, role, status`,
      [
        name.trim(),
        normalizedEmail,
        office.trim(),
        await hashPassword(password),
        status,
      ],
    );
    return result.rows[0];
  } catch (error) {
    if (
      typeof error === "object" &&
      error !== null &&
      "code" in error &&
      error.code === "23505"
    ) {
      fail("Email sudah digunakan oleh akun lain.", 409);
    }
    throw error;
  }
}

async function createAdminEmployee(
  name: unknown,
  employeeId: unknown,
  unitCode: unknown,
  password: unknown,
) {
  if (typeof name !== "string" || !name.trim()) {
    fail("Nama pegawai wajib diisi.");
  }

  const normalizedEmployeeId =
    typeof employeeId === "string" ? employeeId.trim() : "";

  if (!/^\d+$/.test(normalizedEmployeeId)) {
    fail("No. Staff harus berupa angka.");
  }

  const normalizedUnitCode =
    typeof unitCode === "string" ? unitCode.trim() : "";

  if (!normalizedUnitCode) {
    fail("Unit penugasan wajib dipilih.");
  }

  if (
    typeof password !== "string" ||
    !passwordPattern.test(password)
  ) {
    fail(
      "Password harus 12-128 karakter dan mencakup huruf besar, huruf kecil, angka, dan simbol.",
    );
  }

  const passwordHash = await hashPassword(password);
  const client: PoolClient = await pool.connect();

  try {
    await client.query("BEGIN");

    const unitResult = await client.query(
      `SELECT code, name FROM units WHERE code = $1`,
      [normalizedUnitCode],
    );

    if (!unitResult.rowCount) {
      fail("Unit penugasan tidak ditemukan.");
    }

    const unit = unitResult.rows[0];

    // Pastikan No. Staff tersedia di master pegawai.
    // Jika sudah ada dari Excel, data master tidak ditimpa.
    await client.query(
      `INSERT INTO employees (employee_id, name, department)
       VALUES ($1, $2, $3)
       ON CONFLICT (employee_id) DO NOTHING`,
      [
        normalizedEmployeeId,
        name.trim(),
        unit.name,
      ],
    );

    // Buat akun pegawai tanpa email.
    const result = await client.query(
      `INSERT INTO users (
         name,
         email,
         office,
         unit_code,
         employee_id,
         password_hash,
         role,
         status
       )
       VALUES ($1, NULL, $2, $3, $4, $5, 'pegawai', 'ACTIVE')
       RETURNING
         id,
         name,
         employee_id AS "employeeId",
         email,
         office,
         unit_code AS "unitCode",
         role,
         status`,
      [
        name.trim(),
        unit.name,
        unit.code,
        normalizedEmployeeId,
        passwordHash,
      ],
    );

    await client.query("COMMIT");

    return result.rows[0];

  } catch (error) {
    await client.query("ROLLBACK").catch(() => {});

    if (
      typeof error === "object" &&
      error !== null &&
      "code" in error &&
      error.code === "23505"
    ) {
      fail("No. Staff tersebut sudah memiliki akun pegawai.", 409);
    }

    throw error;

  } finally {
    client.release();
  }
}

// =====================================================
// TAMBAHAN: MEMBUAT MASTER PEGAWAI BARU SECARA MANUAL
// POST /api/admin/master-employees
// =====================================================

async function createMasterEmployee(
  name: unknown,
  employeeId: unknown,
  department: unknown,
) {
  if (typeof name !== "string" || !name.trim()) {
    fail("Nama pegawai wajib diisi.");
  }

  const normalizedEmployeeId =
    typeof employeeId === "string" ? employeeId.trim() : "";

  if (!/^\d+$/.test(normalizedEmployeeId)) {
    fail("No. Staff harus berupa angka.");
  }

  if (typeof department !== "string" || !department.trim()) {
    fail("Departemen wajib diisi.");
  }

  try {
    const result = await pool.query(
      `INSERT INTO employees (
         employee_id,
         name,
         department
       )
       VALUES ($1, $2, $3)
       RETURNING
         employee_id AS "employeeId",
         name,
         department`,
      [
        normalizedEmployeeId,
        name.trim(),
        department.trim(),
      ],
    );

    return result.rows[0];

  } catch (error) {
    if (
      typeof error === "object" &&
      error !== null &&
      "code" in error &&
      error.code === "23505"
    ) {
      fail("No. Staff sudah terdaftar di master pegawai.", 409);
    }

    throw error;
  }
}

// =====================================================

function jakartaDate(date = new Date()) {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Jakarta",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(date);
}

function parseDataUrl(
  value: unknown,
  allowedMime: string[],
  maxBytes: number,
) {
  if (typeof value !== "string") fail("File tidak ditemukan.");
  const match = /^data:(image\/(?:jpeg|png)|application\/pdf);base64,([A-Za-z0-9+/=]+)$/.exec(
    value,
  );
  if (!match || !allowedMime.includes(match[1])) {
    fail("Format file tidak didukung.");
  }
  const bytes = Buffer.from(match[2], "base64");
  if (
    bytes.length === 0 ||
    bytes.length > maxBytes ||
    bytes.toString("base64") !== match[2]
  ) {
    fail("Ukuran file atau isi file tidak valid.");
  }
  const validSignature =
    match[1] === "image/jpeg"
      ? bytes[0] === 0xff && bytes[1] === 0xd8
      : match[1] === "image/png"
        ? bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))
        : bytes.subarray(0, 5).toString() === "%PDF-";
  if (!validSignature) fail("Isi file tidak sesuai formatnya.");
  return match[1];
}

function numberField(value: unknown, label: string) {
  if (typeof value !== "number" || !Number.isFinite(value)) {
    fail(`${label} harus berupa angka valid.`);
  }
  return value;
}

async function getEmployees(status: string) {
  const allowed = ["PENDING", "ACTIVE", "REJECTED", "INACTIVE"];
  if (!allowed.includes(status)) fail("Filter status tidak valid.");
  const result = await pool.query(
    `SELECT
        id,
        name,
        employee_id AS "employeeId",
        email,
        office,
        unit_code AS "unitCode",
        role,
        status
      FROM users
      WHERE role = 'pegawai' AND status = $1
      ORDER BY name`,
    [status],
  );
  return result.rows;
}

// =====================================================
// MENGAMBIL MASTER PEGAWAI YANG BELUM MEMILIKI AKUN
// =====================================================

async function getAvailableMasterEmployees() {
  const result = await pool.query(
    `SELECT
        e.employee_id AS "employeeId",
        e.name,
        e.department
     FROM employees e
     WHERE NOT EXISTS (
       SELECT 1
       FROM users u
       WHERE u.employee_id = e.employee_id
     )
     ORDER BY e.name ASC`
  );

  return result.rows;
}

async function attendanceRecords(
  request: Request,
  user: User,
  path: string[],
) {
  const params = new URL(request.url).searchParams;
  const values: unknown[] = [];
  let where = "WHERE TRUE";
  if (user.role !== "admin") {
    values.push(user.id);
    where += ` AND ar.user_id = $${values.length}`;
  } else {
    const employeeId = params.get("employeeId");
    if (employeeId) {
      values.push(employeeId);
      where += ` AND ar.user_id = $${values.length}`;
    }
  }
  const date = params.get("date");
  if (date) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) fail("Format tanggal tidak valid.");
    values.push(date);
    where += ` AND ar.attendance_date = $${values.length}::date`;
  }
  const result = await pool.query(
    `SELECT ar.id, ar.user_id AS "employeeId", u.name AS "employeeName",
            u.email, u.office, ar.attendance_date AS date, ar.type,
            ar.recorded_at AS "recordedAt", ar.latitude, ar.longitude,
            ar.accuracy, ar.altitude, ar.heading, ar.address,
            ar.has_permit AS "hasPermit", ar.late_minutes AS "lateMinutes",
            ar.early_leave_minutes AS "earlyLeaveMinutes",
            ar.status_label AS "statusLabel",
            CASE WHEN $${values.length + 1}::boolean THEN ar.image_data
                 ELSE NULL END AS "imageData"
     FROM attendance_records ar JOIN users u ON u.id = ar.user_id
     ${where}
     ORDER BY ar.recorded_at DESC LIMIT 500`,
    [...values, params.get("includeImages") === "true"],
  );
  return result.rows;
}

async function handle(request: Request) {
  try {
    const method = request.method.toUpperCase();
    if (["POST", "PATCH", "PUT", "DELETE"].includes(method)) {
      validateOrigin(request);
    }
    const path = new URL(request.url).pathname
      .replace(/^\/api\/?/, "")
      .split("/")
      .filter(Boolean)
      .map(decodeURIComponent);
    const [group, action, id] = path;

    if (method === "GET" && group === "health") {
      await ensureSchema();
      await pool.query("SELECT 1");
      return json({ status: "ok", database: "connected" });
    }

    await ensureSchema();

    // =====================================================
    // TAMBAHAN: ENDPOINT DAFTAR UNIT KERJA
    // GET /api/units
    // =====================================================
    if (method === "GET" && group === "units" && !action) {
      const result = await pool.query(
        `SELECT code, name, latitude, longitude, radius
         FROM units
         ORDER BY name ASC`,
      );

      return json({
        units: result.rows,
      });
    }
    // =====================================================

    if (
      method === "GET" &&
      group === "attendance" &&
      action === "records" &&
      id &&
      path[3] === "image"
    ) {
      const current = await requireSession(request);
      const values: string[] = [validId(id)];
      let where = "id = $1";
      if (current.user.role !== "admin") {
        values.push(current.user.id);
        where += " AND user_id = $2";
      }
      const result = await pool.query(
        `SELECT image_data FROM attendance_records WHERE ${where}`,
        values,
      );
      if (!result.rowCount) fail("Foto absensi tidak ditemukan.", 404);
      const match = /^data:(image\/(?:jpeg|png));base64,([A-Za-z0-9+/=]+)$/.exec(
        result.rows[0].image_data,
      );
      if (!match) fail("Data foto absensi tidak valid.", 500);
      return new NextResponse(new Uint8Array(Buffer.from(match[2], "base64")), {
        headers: {
          "Content-Type": match[1],
          "Cache-Control": "private, max-age=300",
          "Content-Disposition": "inline",
          "X-Content-Type-Options": "nosniff",
        },
      });
    }

    if (
      method === "GET" &&
      group === "leave-requests" &&
      action &&
      path[2] === "attachment"
    ) {
      const current = await requireSession(request);
      const values: string[] = [validId(action)];
      let where = "id = $1";
      if (current.user.role !== "admin") {
        values.push(current.user.id);
        where += " AND user_id = $2";
      }
      const result = await pool.query(
        `SELECT attachment_name, attachment_mime_type, attachment_data
         FROM leave_requests WHERE ${where}`,
        values,
      );
      const row = result.rows[0];
      if (!row?.attachment_data) fail("Lampiran pengajuan tidak ditemukan.", 404);
      const mimeType = parseDataUrl(
        row.attachment_data,
        ["application/pdf", "image/jpeg", "image/png"],
        2 * 1024 * 1024,
      );
      const encodedName = encodeURIComponent(row.attachment_name ?? "lampiran");
      return new NextResponse(
        new Uint8Array(Buffer.from(row.attachment_data.split(",")[1], "base64")),
        {
          headers: {
            "Content-Type": mimeType,
            "Content-Disposition": `attachment; filename*=UTF-8''${encodedName}`,
            "Cache-Control": "private, no-store",
            "X-Content-Type-Options": "nosniff",
          },
        },
      );
    }

    if (group === "auth" && action === "register" && method === "POST") {
      const data = await bodyOf(request);
      const user = await createUser(
        data.name,
        data.email,
        data.office,
        data.password,
        "PENDING",
      );
      return json(
        {
          message: "Pendaftaran berhasil dan menunggu persetujuan admin.",
          user,
        },
        201,
      );
    }

    if (group === "auth" && action === "login" && method === "POST") {
      const data = await bodyOf(request);

      // Mendukung identifier baru dan format lama Flutter.
      const rawIdentifier =
        data.identifier ?? data.employeeId ?? data.email;

      const identifier =
        typeof rawIdentifier === "string"
          ? rawIdentifier.trim()
          : "";

      const password =
        typeof data.password === "string"
          ? data.password
          : "";

      if (!identifier || !password) {
        fail("ID Pegawai/email dan password wajib diisi.");
      }

      // Nomor saja = login pegawai.
      // Format email = login admin atau akun lama.
      const isEmployeeId = /^\d+$/.test(identifier);

      const result = await pool.query(
        isEmployeeId
          ? `SELECT * FROM users
             WHERE employee_id = $1 AND role = 'pegawai'`
          : `SELECT * FROM users
             WHERE LOWER(email) = $1`,
        [
          isEmployeeId
            ? identifier
            : identifier.toLowerCase(),
        ],
      );

      const user = result.rows[0];

      if (!user || !(await verifyPassword(password, user.password_hash))) {
        fail("ID Pegawai/email atau password salah.", 401);
      }

      if (user.status === "PENDING") {
        fail("Akun Anda sedang menunggu persetujuan (ACC) admin.", 403);
      }

      if (user.status !== "ACTIVE") {
        fail("Akun Anda ditolak atau dinonaktifkan.", 403);
      }

      const token = newSessionToken();

      await pool.query(
        `INSERT INTO sessions (token_hash, user_id, expires_at)
         VALUES ($1, $2, NOW() + INTERVAL '30 days')`,
        [hashSessionToken(token), user.id],
      );

      return json(
        {
          token,
          user: {
            id: String(user.id),
            employeeId: user.employee_id ?? null,
            name: user.name,
            email: user.email ?? null,
            office: user.office,
            unitCode: user.unit_code ?? null,
            role: user.role,
            status: user.status,
          },
        },
        200,
        { "Set-Cookie": sessionCookie(token) },
      );
    }

    if (group === "auth" && action === "logout" && method === "POST") {
      const current = await sessionFor(request);
      if (current) {
        await pool.query("DELETE FROM sessions WHERE token_hash = $1", [
          current.tokenHash,
        ]);
      }
      return json(
        { status: "ok" },
        200,
        { "Set-Cookie": sessionCookie("", true) },
      );
    }

    if (group === "auth" && action === "me" && method === "GET") {
      const current = await requireSession(request);
      return json({ user: current.user });
    }

    if (group === "attendance" && action === "session" && method === "GET") {
      const current = await requireSession(request);
      if (current.user.role !== "pegawai") {
        fail("Hanya akun pegawai yang memiliki sesi kerja.", 403);
      }
      const date = jakartaDate();
      const result = await pool.query(
        `SELECT check_out_at FROM attendance_sessions
         WHERE user_id = $1 AND attendance_date = $2::date`,
        [current.user.id, date],
      );
      const row = result.rows[0];
      return json({
        attendanceDate: date,
        checkedIn: Boolean(row),
        active: Boolean(row && !row.check_out_at),
        checkedOut: Boolean(row?.check_out_at),
      });
    }

    if (group === "attendance" && action === "records" && method === "GET") {
      const current = await requireSession(request);
      return json({ records: await attendanceRecords(request, current.user, path) });
    }

    if (group === "attendance" && action === "records" && method === "POST") {
      const current = await requireSession(request);
      if (current.user.role !== "pegawai") {
        fail("Hanya akun pegawai yang dapat melakukan absensi.", 403);
      }
      const data = await bodyOf(request);
      const type = data.type;
      if (type !== "CHECK_IN" && type !== "CHECK_OUT") {
        fail("Jenis absensi tidak valid.");
      }
      const recordedAt = new Date(String(data.recordedAt ?? ""));
      if (!Number.isFinite(recordedAt.getTime())) fail("Waktu absensi tidak valid.");
      const today = jakartaDate();
      if (jakartaDate(recordedAt) !== today) {
        fail("Tanggal absensi harus tanggal hari ini.", 403);
      }
      const now = Date.now();
      if (recordedAt.getTime() > now + 5 * 60_000 || recordedAt.getTime() < now - 15 * 60_000) {
        fail("Waktu foto absensi tidak valid atau sudah terlalu lama.", 400);
      }
      const latitude = numberField(data.latitude, "Latitude");
      const longitude = numberField(data.longitude, "Longitude");
      const accuracy = numberField(data.accuracy, "Akurasi");
      const altitude = numberField(data.altitude ?? 0, "Elevasi");
      const heading = data.heading == null ? null : numberField(data.heading, "Kompas");
      if (latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
        fail("Koordinat di luar rentang yang valid.");
      }
      if (accuracy < 0 || accuracy > 10000) fail("Akurasi lokasi tidak valid.");
      if (typeof data.address !== "string") fail("Alamat lokasi tidak valid.");
      parseDataUrl(data.imageData, ["image/jpeg", "image/png"], 3 * 1024 * 1024);

      const client: PoolClient = await pool.connect();
      try {
        await client.query("BEGIN");
        const existing = await client.query(
          `SELECT check_out_at FROM attendance_sessions
           WHERE user_id = $1 AND attendance_date = $2::date FOR UPDATE`,
          [current.user.id, today],
        );
        if (type === "CHECK_IN" && existing.rowCount) {
          fail("Check In hari ini sudah tercatat.", 409);
        }
        if (type === "CHECK_OUT" && (!existing.rowCount || existing.rows[0].check_out_at)) {
          fail("Lakukan Check In sebelum Check Out.", 409);
        }
        const approved = await client.query(
          `SELECT 1 FROM leave_requests WHERE user_id = $1
           AND status = 'APPROVED' AND start_date <= $2::date
           AND end_date >= $2::date LIMIT 1`,
          [current.user.id, today],
        );
        const hasPermit = approved.rows.length > 0;
        const local = new Date(
          recordedAt.toLocaleString("en-US", { timeZone: "Asia/Jakarta" }),
        );
        const minutes = local.getHours() * 60 + local.getMinutes();
        let lateMinutes: number | null = null;
        let earlyLeaveMinutes: number | null = null;
        let statusLabel: string;
        if (type === "CHECK_IN" && minutes <= 450) {
          statusLabel = "Tepat Waktu";
        } else if (type === "CHECK_IN") {
          lateMinutes = minutes - 450;
          statusLabel = `Terlambat ${lateMinutes} menit`;
        } else if (minutes >= 990) {
          statusLabel = "Sesuai Jam Pulang";
        } else {
          earlyLeaveMinutes = 990 - minutes;
          statusLabel = `Pulang Lebih Awal ${earlyLeaveMinutes} menit`;
        }
        if (type === "CHECK_IN") {
          await client.query(
            `INSERT INTO attendance_sessions (user_id, attendance_date, check_in_at)
             VALUES ($1, $2::date, $3)`,
            [current.user.id, today, recordedAt.toISOString()],
          );
        } else {
          await client.query(
            `UPDATE attendance_sessions SET check_out_at = $3
             WHERE user_id = $1 AND attendance_date = $2::date`,
            [current.user.id, today, recordedAt.toISOString()],
          );
        }
        const saved = await client.query(
          `INSERT INTO attendance_records (
             user_id, attendance_date, type, recorded_at, latitude, longitude,
             accuracy, altitude, heading, address, image_data, has_permit,
             late_minutes, early_leave_minutes, status_label
           ) VALUES ($1, $2::date, $3, $4, $5, $6, $7, $8, $9, $10,
                     $11, $12, $13, $14, $15)
           RETURNING id`,
          [
            current.user.id,
            today,
            type,
            recordedAt.toISOString(),
            latitude,
            longitude,
            accuracy,
            altitude,
            heading,
            data.address.trim(),
            data.imageData,
            hasPermit,
            lateMinutes,
            earlyLeaveMinutes,
            statusLabel,
          ],
        );
        await client.query("COMMIT");
        return json(
          {
            id: String(saved.rows[0].id),
            date: today,
            type,
            recordedAt: recordedAt.toISOString(),
            hasPermit,
            lateMinutes,
            earlyLeaveMinutes,
            statusLabel,
          },
          201,
        );
      } catch (error) {
        await client.query("ROLLBACK");
        if (
          typeof error === "object" &&
          error !== null &&
          "code" in error &&
          error.code === "23505"
        ) {
          fail("Absensi hari ini sudah tercatat.", 409);
        }
        throw error;
      } finally {
        client.release();
      }
    }

    if (group === "leave-requests" && method === "GET") {
      const current = await requireSession(request);
      const params = new URL(request.url).searchParams;
      const values: unknown[] = [];
      let where = "WHERE TRUE";
      if (current.user.role !== "admin") {
        values.push(current.user.id);
        where += ` AND lr.user_id = $${values.length}`;
      } else if (params.get("status")) {
        const status = params.get("status")!.toUpperCase();
        if (!["PENDING", "APPROVED", "REJECTED"].includes(status)) {
          fail("Filter status pengajuan tidak valid.");
        }
        values.push(status);
        where += ` AND lr.status = $${values.length}`;
      }
      const result = await pool.query(
        `SELECT lr.id, lr.user_id AS "employeeId", u.name AS "employeeName",
                u.email, u.office, lr.reason, lr.details,
                lr.start_date AS "startDate", lr.end_date AS "endDate",
                lr.created_at AS "createdAt", lr.attachment_name AS "attachmentName",
                lr.attachment_mime_type AS "attachmentMimeType", lr.status
         FROM leave_requests lr JOIN users u ON u.id = lr.user_id
         ${where} ORDER BY lr.created_at DESC LIMIT 2000`,
        values,
      );
      return json({ requests: result.rows });
    }

    if (group === "leave-requests" && method === "POST") {
      const current = await requireSession(request);
      if (current.user.role !== "pegawai") {
        fail("Hanya akun pegawai yang dapat mengajukan izin.", 403);
      }
      const data = await bodyOf(request);
      if (typeof data.reason !== "string" || !data.reason.trim()) {
        fail("Alasan izin wajib diisi.");
      }
      if (typeof data.details !== "string") fail("Keterangan izin tidak valid.");
      const datePattern = /^\d{4}-\d{2}-\d{2}$/;
      const startDate =
        typeof data.startDate === "string" ? new Date(`${data.startDate}T00:00:00Z`) : null;
      const endDate =
        typeof data.endDate === "string" ? new Date(`${data.endDate}T00:00:00Z`) : null;
      if (
        typeof data.startDate !== "string" ||
        typeof data.endDate !== "string" ||
        !datePattern.test(data.startDate) ||
        !datePattern.test(data.endDate) ||
        !startDate ||
        !endDate ||
        Number.isNaN(startDate.getTime()) ||
        Number.isNaN(endDate.getTime()) ||
        startDate.toISOString().slice(0, 10) !== data.startDate ||
        endDate.toISOString().slice(0, 10) !== data.endDate ||
        data.endDate < data.startDate
      ) {
        fail("Rentang tanggal izin tidak valid.");
      }
      let attachmentMime: string | null = null;
      if (data.attachmentData != null) {
        attachmentMime = parseDataUrl(
          data.attachmentData,
          ["application/pdf", "image/jpeg", "image/png"],
          2 * 1024 * 1024,
        );
        if (
          attachmentMime !== data.attachmentMimeType ||
          typeof data.attachmentName !== "string" ||
          !data.attachmentName.trim()
        ) {
          fail("Data lampiran tidak cocok atau tidak lengkap.");
        }
      }
      const result = await pool.query(
        `INSERT INTO leave_requests (
           user_id, reason, details, start_date, end_date,
           attachment_name, attachment_mime_type, attachment_data
         ) VALUES ($1, $2, $3, $4::date, $5::date, $6, $7, $8)
         RETURNING id, status`,
        [
          current.user.id,
          data.reason.trim(),
          data.details.trim(),
          data.startDate,
          data.endDate,
          data.attachmentName ?? null,
          attachmentMime,
          data.attachmentData ?? null,
        ],
      );
      return json(
        { id: String(result.rows[0].id), status: result.rows[0].status },
        201,
      );
    }

    if (
      group === "admin" &&
      action === "leave-requests" &&
      id &&
      method === "PATCH"
    ) {
      await requireSession(request, true);
      const data = await bodyOf(request);
      const status =
        typeof data.status === "string" ? data.status.toUpperCase() : "";
      if (!["APPROVED", "REJECTED"].includes(status)) {
        fail("Status pengajuan tidak valid.");
      }
      const result = await pool.query(
        `UPDATE leave_requests SET status = $1 WHERE id = $2
         RETURNING id, status`,
        [status, validId(id)],
      );
      if (!result.rowCount) fail("Pengajuan izin tidak ditemukan.", 404);
      return json({
        id: String(result.rows[0].id),
        status: result.rows[0].status,
      });
    }

    // =====================================================
    // MASTER PEGAWAI
    // =====================================================

    // GET: Mengambil master pegawai yang belum memiliki akun.
    if (
      group === "admin" &&
      action === "master-employees" &&
      method === "GET"
    ) {
      await requireSession(request, true);

      return json({
        employees: await getAvailableMasterEmployees(),
      });
    }

    // POST: Admin menambahkan master pegawai baru.
    if (
      group === "admin" &&
      action === "master-employees" &&
      method === "POST"
    ) {
      await requireSession(request, true);

      const data = await bodyOf(request);

      const employee = await createMasterEmployee(
        data.name,
        data.employeeId,
        data.department,
      );

      return json({ employee }, 201);
    }

    // =====================================================

    if (group === "admin" && action === "employees" && method === "GET") {
      await requireSession(request, true);
      const status = new URL(request.url).searchParams.get("status") ?? "ACTIVE";
      return json({ employees: await getEmployees(status.toUpperCase()) });
    }

    if (group === "admin" && action === "employees" && method === "POST") {
        await requireSession(request, true);

        const data = await bodyOf(request);

        const user = await createAdminEmployee(
          data.name,
          data.employeeId,
          data.unitCode,
          data.password,
        );

        return json({ user }, 201);
      }

    if (
      group === "admin" &&
      action === "employees" &&
      id &&
      method === "PATCH"
    ) {
      await requireSession(request, true);
      const data = await bodyOf(request);
      const status =
        typeof data.status === "string" ? data.status.toUpperCase() : "";
      if (!["ACTIVE", "REJECTED", "INACTIVE"].includes(status)) {
        fail("Status akun tidak valid.");
      }
      const result = await pool.query(
        `UPDATE users SET status = $1 WHERE id = $2 AND role = 'pegawai'
         RETURNING id`,
        [status, validId(id)],
      );
      if (!result.rowCount) fail("Akun pegawai tidak ditemukan.", 404);
      return json({ status });
    }

    if (group === "location-traces" && method === "POST") {
      const current = await requireSession(request);
      if (current.user.role !== "pegawai") {
        fail("Hanya akun pegawai yang dapat mengirim lokasi.", 403);
      }
      const data = await bodyOf(request);
      const recordedAt = new Date(String(data.recordedAt ?? ""));
      if (!Number.isFinite(recordedAt.getTime())) fail("Waktu lokasi tidak valid.");
      const latitude = numberField(data.latitude, "Latitude");
      const longitude = numberField(data.longitude, "Longitude");
      const accuracy = numberField(data.accuracy, "Akurasi");
      if (
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        accuracy < 0 ||
        accuracy > 10000
      ) {
        fail("Koordinat atau akurasi di luar batas.");
      }
      const today = jakartaDate();
      const local = new Date(
        recordedAt.toLocaleString("en-US", { timeZone: "Asia/Jakarta" }),
      );
      const minutes = local.getHours() * 60 + local.getMinutes();
      if (jakartaDate(recordedAt) !== today || minutes < 450 || minutes >= 990) {
        fail("Perekaman lokasi hanya diizinkan pukul 07:30-16:30 WIB.", 403);
      }
      if (recordedAt.getTime() > Date.now() + 5 * 60_000 || recordedAt.getTime() < Date.now() - 15 * 60_000) {
        fail("Waktu lokasi tidak valid atau terlalu lama.", 400);
      }
      const session = await pool.query(
        `SELECT 1 FROM attendance_sessions
         WHERE user_id = $1 AND attendance_date = $2::date
           AND check_out_at IS NULL`,
        [current.user.id, today],
      );
      if (!session.rowCount) fail("Sesi kerja aktif tidak ditemukan.", 403);
      const recent = await pool.query(
        `SELECT 1 FROM location_traces
         WHERE user_id = $1 AND recorded_at > NOW() - INTERVAL '9 minutes'
         LIMIT 1`,
        [current.user.id],
      );
      if (recent.rowCount) fail("Lokasi sudah direkam dalam 9 menit terakhir.", 429);
      const inserted = await pool.query(
        `INSERT INTO location_traces
           (user_id, recorded_at, latitude, longitude, accuracy, address)
         VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
        [
          current.user.id,
          recordedAt.toISOString(),
          latitude,
          longitude,
          accuracy,
          typeof data.address === "string" ? data.address.trim() : "",
        ],
      );
      return json({ id: String(inserted.rows[0].id) }, 201);
    }

    if (group === "admin" && action === "location-traces" && method === "GET") {
      await requireSession(request, true);
      const params = new URL(request.url).searchParams;
      const date = params.get("date") ?? "";
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) {
        fail("Tanggal harus berformat YYYY-MM-DD.");
      }
      const values: unknown[] = [date];
      let where =
        "WHERE (lt.recorded_at AT TIME ZONE 'Asia/Jakarta')::date = $1::date";
      const employeeId = params.get("employeeId");
      if (employeeId) {
        values.push(employeeId);
        where += ` AND lt.user_id = $${values.length}`;
      }
      const traces = await pool.query(
        `SELECT lt.id, lt.user_id AS "employeeId", u.name AS "employeeName",
                u.email, u.office, lt.recorded_at AS "recordedAt",
                lt.latitude, lt.longitude, lt.accuracy, lt.address
         FROM location_traces lt JOIN users u ON u.id = lt.user_id
         ${where} ORDER BY lt.recorded_at DESC LIMIT 5000`,
        values,
      );
      return json({ traces: traces.rows });
    }

    return json({ error: "Endpoint tidak ditemukan." }, 404);
  } catch (error) {
    if (error instanceof HttpError) return json({ error: error.message }, error.status);
    console.error("API request failed:", error);
    return json({ error: "Terjadi kesalahan server. Periksa log aplikasi." }, 500);
  }
}

export const GET = handle;
export const POST = handle;
export const PATCH = handle;
