"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import type { FormEvent } from "react";

type User = {
  id: string;
  name: string;
  email: string;
  office: string;
  role: "admin" | "pegawai";
};

type RecordRow = {
  id: string;
  employeeName: string;
  office: string;
  type: string;
  recordedAt: string;
  statusLabel: string;
  address: string;
};

type Employee = User & { status: string };
type LeaveRequest = {
  id: string;
  employeeName: string;
  reason: string;
  details: string;
  startDate: string;
  endDate: string;
  status: string;
  attachmentName?: string;
  attachmentMimeType?: string;
};
type WorkSession = {
  checkedIn: boolean;
  active: boolean;
  checkedOut: boolean;
};

async function api<T>(path: string, options: RequestInit = {}): Promise<T> {
  const headers = new Headers(options.headers);
  if (options.body && !headers.has("Content-Type")) {
    headers.set("Content-Type", "application/json");
  }
  const response = await fetch(`/api/${path}`, {
    cache: "no-store",
    ...options,
    credentials: "same-origin",
    headers,
  });
  const data = (await response.json()) as T & { error?: string };
  if (!response.ok) throw new Error(data.error || `Permintaan gagal (${response.status}).`);
  return data;
}

function dateLabel(value: string) {
  return new Date(value).toLocaleString("id-ID", {
    dateStyle: "medium",
    timeStyle: "short",
    timeZone: "Asia/Jakarta",
  });
}

function jakartaToday() {
  const parts = new Intl.DateTimeFormat("en", {
    timeZone: "Asia/Jakarta",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date());
  const value = Object.fromEntries(parts.map(({ type, value }) => [type, value]));
  return `${value.year}-${value.month}-${value.day}`;
}

export default function Home() {
  const [user, setUser] = useState<User | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [mode, setMode] = useState<"login" | "register">("login");
  const [tab, setTab] = useState("home");
  const [records, setRecords] = useState<RecordRow[]>([]);
  const [employees, setEmployees] = useState<Employee[]>([]);
  const [pending, setPending] = useState<Employee[]>([]);
  const [requests, setRequests] = useState<LeaveRequest[]>([]);
  const [workSession, setWorkSession] = useState<WorkSession>({
    checkedIn: false,
    active: false,
    checkedOut: false,
  });
  const [sessionLoaded, setSessionLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [cameraOpen, setCameraOpen] = useState(false);
  const [trackingConsent, setTrackingConsent] = useState(false);
  const [trackingActive, setTrackingActive] = useState(false);
  const [capture, setCapture] = useState<{
    data: string;
    latitude: number;
    longitude: number;
    accuracy: number;
    address: string;
  } | null>(null);
  const [mediaError, setMediaError] = useState("");
  const videoRef = useRef<HTMLVideoElement>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const reload = useCallback(async () => {
    if (!user) return;
    const recordData = await api<{ records: RecordRow[] }>("attendance/records");
    setRecords(recordData.records);
    const leaveData = await api<{ requests: LeaveRequest[] }>("leave-requests");
    setRequests(leaveData.requests);
    if (user.role === "pegawai") {
      setWorkSession(await api<WorkSession>("attendance/session"));
      setSessionLoaded(true);
    } else {
      const [active, waiting] = await Promise.all([
        api<{ employees: Employee[] }>("admin/employees?status=ACTIVE"),
        api<{ employees: Employee[] }>("admin/employees?status=PENDING"),
      ]);
      setEmployees(active.employees);
      setPending(waiting.employees);
      setSessionLoaded(true);
    }
  }, [user]);

  useEffect(() => {
    api<{ user: User }>("auth/me")
      .then(({ user: current }) => setUser(current))
      .catch((reason: unknown) => {
        const message = reason instanceof Error ? reason.message : String(reason);
        if (!message.startsWith("Sesi login tidak valid")) {
          setError(`Gagal memeriksa koneksi aplikasi: ${message}`);
        }
      })
      .finally(() => setLoading(false));
  }, []);

  useEffect(() => {
    if (!user) return;
    reload().catch((reason: unknown) => setError(String(reason)));
  }, [user, reload]);

  useEffect(
    () => () => {
      streamRef.current?.getTracks().forEach((track) => track.stop());
    },
    [],
  );

  useEffect(() => {
    if (
      !user ||
      user.role !== "pegawai" ||
      !workSession.active ||
      !trackingConsent
    ) {
      setTrackingActive(false);
      return;
    }

    let stopped = false;
    let sending = false;
    const sendLocation = async () => {
      if (stopped || sending) return;
      const currentTime = new Date();
      const timeParts = new Intl.DateTimeFormat("en", {
        timeZone: "Asia/Jakarta",
        hour: "2-digit",
        minute: "2-digit",
        hourCycle: "h23",
      }).formatToParts(currentTime);
      const hour = Number(timeParts.find((part) => part.type === "hour")?.value);
      const minute = Number(
        timeParts.find((part) => part.type === "minute")?.value,
      );
      const minutes = hour * 60 + minute;
      if (minutes < 450 || minutes >= 990) {
        setTrackingActive(false);
        return;
      }

      sending = true;
      try {
        const position = await new Promise<GeolocationPosition>(
          (resolve, reject) =>
            navigator.geolocation.getCurrentPosition(resolve, reject, {
              enableHighAccuracy: true,
              timeout: 20000,
              maximumAge: 0,
            }),
        );
        await api("location-traces", {
          method: "POST",
          body: JSON.stringify({
            recordedAt: new Date().toISOString(),
            latitude: position.coords.latitude,
            longitude: position.coords.longitude,
            accuracy: position.coords.accuracy,
            address: `${position.coords.latitude.toFixed(6)}, ${position.coords.longitude.toFixed(6)}`,
          }),
        });
        if (!stopped) setTrackingActive(true);
      } catch (reason) {
        if (!stopped) {
          setTrackingActive(false);
          setError(
            `Pelacakan lokasi gagal: ${reason instanceof Error ? reason.message : String(reason)}`,
          );
        }
      } finally {
        sending = false;
      }
    };

    void sendLocation();
    const timer = window.setInterval(() => void sendLocation(), 10 * 60 * 1000);
    return () => {
      stopped = true;
      window.clearInterval(timer);
    };
  }, [user, workSession.active, trackingConsent]);

  async function submitAuth(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    const form = new FormData(event.currentTarget);
    const payload = Object.fromEntries(form.entries());
    try {
      if (mode === "register") {
        await api("auth/register", {
          method: "POST",
          body: JSON.stringify(payload),
        });
        setNotice("Pendaftaran terkirim. Tunggu persetujuan admin.");
        setMode("login");
      } else {
        const result = await api<{ user: User }>("auth/login", {
          method: "POST",
          body: JSON.stringify(payload),
        });
        setUser(result.user);
        setSessionLoaded(false);
        setTab("home");
      }
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : String(reason));
    } finally {
      setBusy(false);
    }
  }

  async function logout() {
    await api("auth/logout", { method: "POST", body: "{}" }).catch(() => undefined);
    setUser(null);
    setRecords([]);
    setSessionLoaded(false);
    setTrackingConsent(false);
    setTab("home");
    stopCamera();
  }

  function stopCamera() {
    streamRef.current?.getTracks().forEach((track) => track.stop());
    streamRef.current = null;
    setCameraOpen(false);
  }

  async function startCamera() {
    setError("");
    setMediaError("");
    setCapture(null);
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: "environment" }, width: { ideal: 1600 } },
        audio: false,
      });
      streamRef.current = stream;
      setCameraOpen(true);
      if (videoRef.current) videoRef.current.srcObject = stream;
    } catch (reason) {
      setMediaError(
        `Kamera tidak dapat dibuka. Izinkan kamera dan buka situs melalui HTTPS. (${String(reason)})`,
      );
    }
  }

  async function takePhoto() {
    const video = videoRef.current;
    if (!video || !video.videoWidth) {
      setMediaError("Kamera belum siap. Tunggu beberapa saat lalu coba lagi.");
      return;
    }
    setBusy(true);
    setMediaError("");
    try {
      const position = await new Promise<GeolocationPosition>((resolve, reject) =>
        navigator.geolocation.getCurrentPosition(resolve, reject, {
          enableHighAccuracy: true,
          timeout: 20000,
          maximumAge: 0,
        }),
      );
      const canvas = document.createElement("canvas");
      canvas.width = video.videoWidth;
      canvas.height = video.videoHeight;
      const context = canvas.getContext("2d");
      if (!context) throw new Error("Tidak dapat memproses foto.");
      context.drawImage(video, 0, 0, canvas.width, canvas.height);
      const stampHeight = Math.max(100, Math.round(canvas.width * 0.13));
      context.fillStyle = "rgba(8, 24, 43, .76)";
      context.fillRect(0, canvas.height - stampHeight, canvas.width, stampHeight);
      context.fillStyle = "#fff";
      context.font = `600 ${Math.max(14, Math.round(canvas.width * 0.025))}px Arial`;
      const time = new Intl.DateTimeFormat("id-ID", {
        dateStyle: "medium",
        timeStyle: "medium",
        timeZone: "Asia/Jakarta",
      }).format(new Date());
      const lines = [
        `PT BPR BANK DAERAH PATI  |  ${time} WIB`,
        `${position.coords.latitude.toFixed(6)}, ${position.coords.longitude.toFixed(6)}`,
        `Akurasi GPS ±${Math.round(position.coords.accuracy)} m`,
        user?.name ?? "",
      ];
      const lineHeight = stampHeight / lines.length;
      lines.forEach((line, index) =>
        context.fillText(line, 14, canvas.height - stampHeight + lineHeight * (index + 0.75)),
      );
      const data = canvas.toDataURL("image/jpeg", 0.78);
      if (data.length > 4_200_000) {
        throw new Error("Foto terlalu besar. Ulangi dengan jarak kamera lebih dekat.");
      }
      setCapture({
        data,
        latitude: position.coords.latitude,
        longitude: position.coords.longitude,
        accuracy: position.coords.accuracy,
        address: `${position.coords.latitude.toFixed(6)}, ${position.coords.longitude.toFixed(6)}`,
      });
      stopCamera();
    } catch (reason) {
      setMediaError(
        reason instanceof GeolocationPositionError
          ? "Lokasi tidak dapat diambil. Izinkan akses lokasi dan pastikan GPS aktif."
          : reason instanceof Error
            ? reason.message
            : String(reason),
      );
    } finally {
      setBusy(false);
    }
  }

  async function submitAttendance(type: "CHECK_IN" | "CHECK_OUT") {
    if (!capture) {
      setMediaError("Ambil foto dan lokasi terlebih dahulu.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      await api("attendance/records", {
        method: "POST",
        body: JSON.stringify({
          type,
          recordedAt: new Date().toISOString(),
          ...capture,
          altitude: 0,
          heading: null,
        }),
      });
      setCapture(null);
      setNotice(`Absensi ${type === "CHECK_IN" ? "masuk" : "pulang"} berhasil tersimpan di server.`);
      await reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : String(reason));
    } finally {
      setBusy(false);
    }
  }

  async function submitLeave(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const formElement = event.currentTarget;
      const form = new FormData(formElement);
      const file = form.get("attachment");
      let attachmentData: string | undefined;
      let attachmentMimeType: string | undefined;
      let attachmentName: string | undefined;
      if (file instanceof File && file.size > 0) {
        if (file.size > 2 * 1024 * 1024) throw new Error("Ukuran lampiran maksimal 2 MB.");
        if (!["application/pdf", "image/jpeg", "image/png"].includes(file.type)) {
          throw new Error("Lampiran harus berupa PDF, JPG, atau PNG.");
        }
        attachmentData = await new Promise<string>((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => resolve(String(reader.result));
          reader.onerror = () => reject(new Error("Lampiran tidak dapat dibaca."));
          reader.readAsDataURL(file);
        });
        attachmentMimeType = file.type;
        attachmentName = file.name;
      }
      await api("leave-requests", {
        method: "POST",
        body: JSON.stringify({
          reason: form.get("reason"),
          details: form.get("details"),
          startDate: form.get("startDate"),
          endDate: form.get("endDate"),
          attachmentData,
          attachmentMimeType,
          attachmentName,
        }),
      });
      formElement.reset();
      setNotice("Pengajuan izin berhasil dikirim ke server.");
      await reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : String(reason));
    } finally {
      setBusy(false);
    }
  }

  async function updateStatus(path: string, status: string) {
    setBusy(true);
    try {
      await api(path, { method: "PATCH", body: JSON.stringify({ status }) });
      await reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : String(reason));
    } finally {
      setBusy(false);
    }
  }

  async function createEmployee(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    try {
      const formElement = event.currentTarget;
      const payload = Object.fromEntries(new FormData(formElement).entries());
      await api("admin/employees", {
        method: "POST",
        body: JSON.stringify(payload),
      });
      formElement.reset();
      setNotice("Akun pegawai berhasil dibuat.");
      await reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : String(reason));
    } finally {
      setBusy(false);
    }
  }

  if (loading) return <main className="loading">Memuat aplikasi…</main>;
  if (!user) {
    return (
      <main className="auth-page">
        <section className="auth-banner">
          <div className="brand-mark">BDP</div>
          <p className="eyebrow">PT BPR BANK DAERAH PATI</p>
          <h1>Absensi Foto GPS</h1>
          <p>Presensi kerja yang tercatat dengan bukti foto dan lokasi.</p>
          <div className="auth-features"><span>● Foto langsung</span><span>● Verifikasi lokasi</span><span>● Rekap tersimpan di server</span></div>
        </section>
        <section className="auth-card">
          <p className="eyebrow">{mode === "login" ? "AKSES PEGAWAI" : "AKUN BARU"}</p>
          <h2>{mode === "login" ? "Selamat datang" : "Daftar pegawai"}</h2>
          <p className="muted">{mode === "login" ? "Masuk untuk melanjutkan ke absensi." : "Akun baru perlu persetujuan admin sebelum dapat masuk."}</p>
          <form onSubmit={submitAuth} className="form-stack">
            {mode === "register" && <>
              <label>Nama lengkap<input required name="name" autoComplete="name" /></label>
              <label>Kantor Kas<input required name="office" /></label>
            </>}
            <label>Email<input required type="email" name="email" autoComplete="username" /></label>
            <label>Password<input required type="password" name="password" minLength={12} autoComplete={mode === "login" ? "current-password" : "new-password"} /></label>
            {mode === "register" && <small>Minimal 12 karakter, berisi huruf besar, huruf kecil, angka, dan simbol.</small>}
            <button className="primary full" disabled={busy}>{busy ? "Memproses…" : mode === "login" ? "Masuk" : "Daftar"}</button>
          </form>
          {notice && <p className="notice">{notice}</p>}
          {error && <p className="error">{error}</p>}
          <button className="link-button" onClick={() => { setMode(mode === "login" ? "register" : "login"); setError(""); }}>
            {mode === "login" ? "Belum punya akun? Daftar pegawai" : "Sudah punya akun? Masuk"}
          </button>
        </section>
      </main>
    );
  }

  const visibleTabs = user.role === "admin"
    ? [["home", "Ringkasan"], ["employees", "Pegawai"], ["requests", "Pengajuan izin"], ["locations", "Lokasi"]]
    : [["home", "Absensi"], ["leave", "Ajukan izin"]];

  return (
    <main className="app-shell">
      <aside className="sidebar">
        <div className="sidebar-brand"><div className="brand-mark small">BDP</div><div><b>Absensi GPS</b><small>Bank Daerah Pati</small></div></div>
        <nav>{visibleTabs.map(([key, label]) => <button key={key} className={tab === key ? "nav-item selected" : "nav-item"} onClick={() => { setTab(key); setError(""); }}>{label}</button>)}</nav>
        <div className="sidebar-user"><div className="avatar">{user.name.slice(0, 1).toUpperCase()}</div><div className="user-copy"><b>{user.name}</b><small>{user.role === "admin" ? "Administrator" : user.office}</small></div><button className="logout" onClick={logout} title="Keluar">↪</button></div>
      </aside>
      <section className="main-panel">
        <header className="topbar"><div><p className="eyebrow">PORTAL PRESENSI</p><h1>{visibleTabs.find(([key]) => key === tab)?.[1]}</h1></div><button className="outline" onClick={() => reload().catch((reason: unknown) => setError(String(reason)))}>Muat ulang</button></header>
        <div className="content">
          {error && <div className="alert error">{error}<button onClick={() => setError("")}>×</button></div>}
          {notice && <div className="alert notice">{notice}<button onClick={() => setNotice("")}>×</button></div>}
          {tab === "home" && user.role === "pegawai" &&           <div className="grid-two">
            <section className="panel camera-panel">
              <div className="section-heading"><div><p className="eyebrow">PRESENSI HARI INI</p><h2>Foto dan lokasi</h2></div><span className="live-dot">GPS</span></div>
              <p className="muted">Gunakan perangkat yang memiliki kamera dan izinkan akses lokasi. Situs hosting harus memakai HTTPS.</p>
              <div className="camera-frame">
                {capture ? <img src={capture.data} alt="Pratinjau foto absensi dengan watermark" /> : <video ref={videoRef} autoPlay playsInline muted />}
                {!capture && !streamRef.current && <div className="camera-placeholder"><span>◎</span><b>Kamera belum dibuka</b><small>Foto akan dilengkapi waktu dan koordinat.</small></div>}
              </div>
              {mediaError && <p className="error">{mediaError}</p>}
              <div className="button-row">
                {!capture ? <><button className="outline" onClick={startCamera}>Buka kamera</button><button className="primary" disabled={!cameraOpen || busy} onClick={takePhoto}>{busy ? "Mengambil lokasi…" : "Ambil foto + GPS"}</button></> : <><button className="outline" onClick={() => { setCapture(null); startCamera(); }}>Foto ulang</button><button className="primary" disabled={!sessionLoaded || busy || workSession.checkedIn} onClick={() => submitAttendance("CHECK_IN")}>Simpan Check In</button><button className="secondary" disabled={!sessionLoaded || busy || !workSession.active} onClick={() => submitAttendance("CHECK_OUT")}>Simpan Check Out</button></>}
              <p className="privacy-note">{workSession.checkedOut ? "Absensi hari ini sudah selesai." : workSession.active ? "Sesi kerja aktif. Check Out tersedia setelah mengambil foto." : workSession.checkedIn ? "Check In hari ini sudah tercatat." : "Check In belum dilakukan hari ini."}</p>
              {workSession.active && !trackingConsent && <div className="tracking-box"><p>Selama Check In, lokasi browser dapat dikirim ke admin setiap 10 menit pada jam kerja. Pelacakan berhenti saat Check Out; tab browser harus tetap aktif.</p><button className="outline" onClick={() => setTrackingConsent(true)}>Setuju & mulai pelacakan</button></div>}
              {workSession.active && trackingConsent && <p className={trackingActive ? "tracking-ok" : "privacy-note"}>{trackingActive ? "Pelacakan lokasi aktif pada tab ini." : "Menghubungkan pelacakan lokasi…"}</p>}
              </div>
              <p className="privacy-note">Foto dan lokasi dikirim ke server setelah tombol simpan ditekan.</p>
            </section>
            <section className="panel"><div className="section-heading"><div><p className="eyebrow">RIWAYAT PRIBADI</p><h2>Absensi terakhir</h2></div><span className="count">{records.length}</span></div>
              {records.length === 0 ? <div className="empty">Belum ada absensi tersimpan.</div> : <div className="record-list">{records.map((record) => <article className="record" key={record.id}>
                    <a className="thumb empty-thumb" href={`/api/attendance/records/${record.id}/image`} target="_blank" rel="noreferrer">FOTO</a>
                <div className="record-info"><b>{record.type === "CHECK_IN" ? "Masuk" : "Pulang"} · {dateLabel(record.recordedAt)}</b><span>{record.statusLabel}</span><small>{record.address}</small><a href={`/api/attendance/records/${record.id}/image`} target="_blank" rel="noreferrer">Lihat foto bukti</a></div>
              </article>)}</div>}
            </section>
          </div>}
          {tab === "home" && user.role === "admin" && <section className="panel">
            <div className="section-heading"><div><p className="eyebrow">DASHBOARD ADMIN</p><h2>Rekap absensi</h2></div><span className="count">{records.length} catatan</span></div>
            <div className="stats"><div><strong>{employees.length}</strong><span>Pegawai aktif</span></div><div><strong>{pending.length}</strong><span>Menunggu persetujuan</span></div><div><strong>{records.length}</strong><span>Rekaman absensi</span></div></div>
            <RecordTable records={records} />
          </section>}
          {tab === "employees" && user.role === "admin" && <div className="grid-two">
            <section className="panel"><div className="section-heading"><div><p className="eyebrow">PERMINTAAN AKUN</p><h2>Menunggu persetujuan</h2></div><span className="count">{pending.length}</span></div>
              {pending.length === 0 ? <div className="empty">Tidak ada pendaftaran baru.</div> : pending.map((employee) => <article className="employee-row" key={employee.id}><div><b>{employee.name}</b><small>{employee.email} · {employee.office}</small></div><div className="button-row compact"><button className="primary" disabled={busy} onClick={() => updateStatus(`admin/employees/${employee.id}`, "ACTIVE")}>Setujui</button><button className="danger" disabled={busy} onClick={() => updateStatus(`admin/employees/${employee.id}`, "REJECTED")}>Tolak</button></div></article>)}
            </section>
            <section className="panel"><p className="eyebrow">AKUN AKTIF</p><h2>Tambah pegawai</h2><form className="form-stack" onSubmit={createEmployee}><label>Nama<input required name="name" /></label><label>Email<input required type="email" name="email" /></label><label>Kantor Kas<input required name="office" /></label><label>Password<input required type="password" name="password" minLength={12} /></label><button className="primary" disabled={busy}>Buat akun</button></form>
              <div className="employee-list">{employees.map((employee) => <div className="simple-row" key={employee.id}><b>{employee.name}</b><span>{employee.office}</span></div>)}</div>
            </section>
          </div>}
          {tab === "requests" && user.role === "admin" && <section className="panel"><div className="section-heading"><div><p className="eyebrow">PERSETUJUAN</p><h2>Pengajuan izin</h2></div><span className="count">{requests.length}</span></div>
            {requests.length === 0 ? <div className="empty">Belum ada pengajuan.</div> : requests.map((item) => <article className="leave-row" key={item.id}><div><b>{item.employeeName} · {item.reason}</b><small>{item.startDate} – {item.endDate} · {item.details}</small>{item.attachmentName && <a href={`/api/leave-requests/${item.id}/attachment`}>Unduh {item.attachmentName}</a>}</div><div>{item.status === "PENDING" ? <div className="button-row compact"><button className="primary" disabled={busy} onClick={() => updateStatus(`admin/leave-requests/${item.id}`, "APPROVED")}>Setujui</button><button className="danger" disabled={busy} onClick={() => updateStatus(`admin/leave-requests/${item.id}`, "REJECTED")}>Tolak</button></div> : <span className="status">{item.status}</span>}</div></article>)}
          </section>}
          {tab === "leave" && user.role === "pegawai" && <div className="grid-two">
            <section className="panel"><p className="eyebrow">FORMULIR</p><h2>Ajukan izin</h2><form className="form-stack" onSubmit={submitLeave}><label>Jenis / alasan izin<input required name="reason" placeholder="Sakit, keperluan keluarga, dan lainnya" /></label><div className="form-two"><label>Tanggal mulai<input required type="date" name="startDate" /></label><label>Tanggal selesai<input required type="date" name="endDate" /></label></div><label>Keterangan<textarea name="details" rows={4} /></label><label>Lampiran (opsional, maks. 2 MB)<input type="file" name="attachment" accept=".pdf,.jpg,.jpeg,.png" /></label><button className="primary" disabled={busy}>Kirim pengajuan</button></form></section>
            <section className="panel"><p className="eyebrow">RIWAYAT ANDA</p><h2>Status pengajuan</h2>{requests.length === 0 ? <div className="empty">Belum ada pengajuan.</div> : requests.map((item) => <article className="leave-row" key={item.id}><div><b>{item.reason}</b><small>{item.startDate} – {item.endDate}</small><small>{item.details}</small>{item.attachmentName && <a href={`/api/leave-requests/${item.id}/attachment`}>Unduh {item.attachmentName}</a>}</div><span className={`status ${item.status.toLowerCase()}`}>{item.status}</span></article>)}</section>
          </div>}
          {tab === "locations" && user.role === "admin" && <LocationPanel employees={employees} />}
        </div>
      </section>
    </main>
  );
}

function RecordTable({ records }: { records: RecordRow[] }) {
  if (!records.length) return <div className="empty">Belum ada rekaman absensi.</div>;
  return <div className="table-wrap"><table><thead><tr><th>Pegawai</th><th>Jenis</th><th>Waktu WIB</th><th>Status</th><th>Bukti</th></tr></thead><tbody>
    {records.map((record) => <tr key={record.id}><td><b>{record.employeeName}</b><small>{record.office}</small></td><td>{record.type === "CHECK_IN" ? "Masuk" : "Pulang"}</td><td>{dateLabel(record.recordedAt)}</td><td>{record.statusLabel}</td><td><a href={`/api/attendance/records/${record.id}/image`} target="_blank" rel="noreferrer">Lihat foto</a></td></tr>)}
  </tbody></table></div>;
}

function LocationPanel({ employees }: { employees: Employee[] }) {
  const [date, setDate] = useState(jakartaToday);
  const [employeeId, setEmployeeId] = useState("");
  const [rows, setRows] = useState<Array<{ id: string; employeeName: string; recordedAt: string; latitude: number; longitude: number; accuracy: number; address: string }>>([]);
  const [error, setError] = useState("");
  const load = useCallback(() => {
    const query = new URLSearchParams({ date, ...(employeeId ? { employeeId } : {}) });
    api<{ traces: typeof rows }>(`admin/location-traces?${query}`)
      .then(({ traces }) => { setRows(traces); setError(""); })
      .catch((reason: unknown) => setError(String(reason)));
  }, [date, employeeId]);
  useEffect(() => { load(); }, [load]);
  return <section className="panel"><div className="section-heading"><div><p className="eyebrow">PELACAKAN</p><h2>Riwayat lokasi kerja</h2></div></div>
    <div className="filters"><label>Tanggal<input type="date" value={date} onChange={(event) => setDate(event.target.value)} /></label><label>Pegawai<select value={employeeId} onChange={(event) => setEmployeeId(event.target.value)}><option value="">Semua pegawai</option>{employees.map((employee) => <option key={employee.id} value={employee.id}>{employee.name}</option>)}</select></label><button className="outline" onClick={load}>Cari</button></div>
    {error && <p className="error">{error}</p>}
    {rows.length === 0 ? <div className="empty">Tidak ada titik lokasi untuk filter ini.</div> : <div className="table-wrap"><table><thead><tr><th>Pegawai</th><th>Waktu</th><th>Koordinat</th><th>Akurasi</th><th>Alamat</th><th>Peta</th></tr></thead><tbody>{rows.map((row) => <tr key={row.id}><td>{row.employeeName}</td><td>{dateLabel(row.recordedAt)}</td><td>{row.latitude.toFixed(6)}, {row.longitude.toFixed(6)}</td><td>±{Math.round(row.accuracy)} m</td><td>{row.address}</td><td><a href={`https://maps.google.com/?q=${row.latitude},${row.longitude}`} target="_blank" rel="noreferrer">Buka</a></td></tr>)}</tbody></table></div>}
  </section>;
}
