"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import styles from "./dash.module.css";
import { GrowthChart, type ChartPoint } from "./GrowthChart";

const LOGO = "https://i.postimg.cc/RVqqZZvX/astraxbg.png";

interface KeyRow {
  id: number;
  key_value: string;
  status: string | null;
  duration_type: string | null;
  first_used_at: string | null;
  expires_at: string | null;
  hwid: string | null;
  hwid_lock: boolean | null;
  source: string | null;
  roblox_username: string | null;
  roblox_user_id: string | null;
  disabled_at: string | null;
  created_at: string | null;
  effective_status: "unused" | "active" | "expired" | "disabled";
}

type ToastKind = "info" | "ok" | "err";
interface Modal {
  kind: "delete" | "disable" | "enable" | "reset";
  row: KeyRow;
}
type Tab = "keys" | "analytics" | "players";
type Range = "24h" | "7d" | "14d" | "30d" | "all";

interface PlayerRow {
  user_id: number;
  username: string | null;
  display_name: string | null;
  place_id: number | null;
  place_name: string | null;
  last_seen: string | null;
}

const DURATION_LABELS: Record<string, string> = {
  "1d": "1 day",
  "3d": "3 days",
  "7d": "7 days",
  "14d": "14 days",
  "30d": "30 days",
  lifetime: "Lifetime",
  admin: "Admin",
};

const RANGES: { id: Range; label: string }[] = [
  { id: "24h", label: "24 hours" },
  { id: "7d", label: "7 days" },
  { id: "14d", label: "14 days" },
  { id: "30d", label: "30 days" },
  { id: "all", label: "All time" },
];

function fmt(v: string | null): string {
  if (!v) return "—";
  try {
    return new Date(v).toLocaleString("en-US");
  } catch {
    return "—";
  }
}

function startOfHour(d: Date) {
  const x = new Date(d);
  x.setMinutes(0, 0, 0);
  return x;
}
function startOfDay(d: Date) {
  const x = new Date(d);
  x.setHours(0, 0, 0, 0);
  return x;
}

interface GenStat {
  bucket: string;
  count: number;
}

function bucketTime(b: string): number {
  return Date.parse(`${b}:00:00Z`);
}

function buildBuckets(stats: GenStat[], range: Range): ChartPoint[] {
  const pts = stats
    .map((s) => ({ t: bucketTime(s.bucket), c: s.count }))
    .filter((p) => Number.isFinite(p.t));

  const sumIn = (a: number, b: number) =>
    pts.filter((p) => p.t >= a && p.t < b).reduce((s, p) => s + p.c, 0);

  const now = new Date();

  if (range === "24h") {
    const out: ChartPoint[] = [];
    const base = startOfHour(now);
    for (let i = 23; i >= 0; i--) {
      const start = new Date(base.getTime() - i * 3_600_000);
      out.push({
        label: start.toLocaleTimeString("en-US", { hour: "numeric" }),
        value: sumIn(start.getTime(), start.getTime() + 3_600_000),
      });
    }
    return out;
  }

  let days: number;
  if (range === "7d") days = 7;
  else if (range === "14d") days = 14;
  else if (range === "30d") days = 30;
  else {
    if (pts.length === 0) days = 7;
    else {
      const earliest = startOfDay(new Date(Math.min(...pts.map((p) => p.t))));
      days = Math.round((startOfDay(now).getTime() - earliest.getTime()) / 86_400_000) + 1;
      days = Math.min(Math.max(1, days), 365);
    }
  }

  const out: ChartPoint[] = [];
  const today = startOfDay(now);
  for (let i = days - 1; i >= 0; i--) {
    const start = new Date(today.getTime() - i * 86_400_000);
    out.push({
      label: start.toLocaleDateString("en-US", { month: "short", day: "numeric" }),
      value: sumIn(start.getTime(), start.getTime() + 86_400_000),
    });
  }
  return out;
}

async function api<T = unknown>(
  path: string,
  init?: RequestInit,
): Promise<{ status: number; data: T | null }> {
  const res = await fetch(path, { credentials: "include", cache: "no-store", ...init });
  const text = await res.text();
  let data: T | null = null;
  try {
    data = text ? (JSON.parse(text) as T) : null;
  } catch {
    data = null;
  }
  return { status: res.status, data };
}

export function DashboardClient() {
  const [ready, setReady] = useState(false);
  const [authed, setAuthed] = useState(false);
  const [tab, setTab] = useState<Tab>("keys");
  const [range, setRange] = useState<Range>("7d");

  const [loginUser, setLoginUser] = useState("");
  const [loginPass, setLoginPass] = useState("");
  const [loginBusy, setLoginBusy] = useState(false);
  const [loginMsg, setLoginMsg] = useState<{ text: string; ok: boolean }>({ text: "", ok: true });

  const [keys, setKeys] = useState<KeyRow[]>([]);
  const [stats, setStats] = useState<GenStat[]>([]);
  const [query, setQuery] = useState("");
  const [duration, setDuration] = useState("1d");
  const [hwidLock, setHwidLock] = useState(true);
  const [createBusy, setCreateBusy] = useState(false);
  const [lastKey, setLastKey] = useState("");

  const [modal, setModal] = useState<Modal | null>(null);
  const [modalBusy, setModalBusy] = useState(false);

  const [players, setPlayers] = useState<PlayerRow[]>([]);
  const [totalSeen, setTotalSeen] = useState(0);

  const [toast, setToast] = useState<{ text: string; kind: ToastKind } | null>(null);
  const toastTimer = useRef<number | undefined>(undefined);

  const showToast = useCallback((text: string, kind: ToastKind = "info") => {
    if (toastTimer.current) window.clearTimeout(toastTimer.current);
    setToast({ text, kind });
    toastTimer.current = window.setTimeout(() => setToast(null), 1700);
  }, []);

  const loadKeys = useCallback(
    async (silent: boolean) => {
      const { status, data } = await api<KeyRow[]>("/api/admin/keys");
      if (status === 401) {
        setAuthed(false);
        return;
      }
      if (!Array.isArray(data)) {
        if (!silent) showToast("Couldn't load keys", "err");
        return;
      }
      setKeys(data);
    },
    [showToast],
  );

  const loadStats = useCallback(async () => {
    const { status, data } = await api<GenStat[]>("/api/admin/stats");
    if (status === 200 && Array.isArray(data)) setStats(data);
  }, []);

  const loadPlayers = useCallback(async () => {
    const { status, data } = await api<{ total: number; players: PlayerRow[] }>(
      "/api/admin/players",
    );
    if (status === 200 && data && Array.isArray(data.players)) {
      setPlayers(data.players);
      setTotalSeen(Number(data.total) || 0);
    }
  }, []);

  useEffect(() => {
    (async () => {
      const { status } = await api<{ ok: boolean }>("/api/admin/me");
      setAuthed(status === 200);
      setReady(true);
      if (status === 200) {
        loadKeys(true);
        loadStats();
        loadPlayers();
      }
    })();
  }, [loadKeys, loadStats, loadPlayers]);

  useEffect(() => {
    if (!authed) return;
    const i = window.setInterval(() => {
      loadKeys(true);
      loadStats();
      loadPlayers();
    }, 4000);
    return () => window.clearInterval(i);
  }, [authed, loadKeys, loadStats, loadPlayers]);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return keys;
    return keys.filter((k) =>
      [k.key_value, k.effective_status, k.duration_type, k.hwid, k.roblox_username, k.roblox_user_id]
        .map((x) => String(x || "").toLowerCase())
        .some((s) => s.includes(q)),
    );
  }, [keys, query]);

  const keyStats = useMemo(() => {
    let active = 0;
    let unused = 0;
    let expired = 0;
    for (const k of keys) {
      if (k.effective_status === "active") active++;
      else if (k.effective_status === "unused") unused++;
      else if (k.effective_status === "expired") expired++;
    }
    return { total: keys.length, active, unused, expired };
  }, [keys]);

  const chartData = useMemo(() => buildBuckets(stats, range), [stats, range]);

  const kpis = useMemo(() => {
    const pts = stats
      .map((s) => ({ t: bucketTime(s.bucket), c: s.count }))
      .filter((p) => Number.isFinite(p.t));
    const now = Date.now();
    const sumSince = (since: number) =>
      pts.filter((p) => p.t >= since).reduce((s, p) => s + p.c, 0);
    const total = pts.reduce((s, p) => s + p.c, 0);
    const last7 = sumSince(now - 7 * 86_400_000);
    return {
      systemTotal: total,
      last24: sumSince(now - 86_400_000),
      last7,
      perDay: (last7 / 7).toFixed(1),
    };
  }, [stats]);

  async function doLogin() {
    setLoginMsg({ text: "", ok: true });
    const u = loginUser.trim();
    const p = loginPass;
    if (!u || !p) {
      setLoginMsg({ text: "Enter your username and password.", ok: false });
      return;
    }
    setLoginBusy(true);
    const { status, data } = await api<{ ok: boolean; message?: string }>("/api/admin/login", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ username: u, password: p }),
    });
    setLoginBusy(false);
    if (status === 200 && data?.ok) {
      setAuthed(true);
      setLoginUser("");
      setLoginPass("");
      loadKeys(true);
    } else if (status === 429) {
      setLoginMsg({ text: data?.message || "Too many tries. Wait a bit.", ok: false });
    } else {
      setLoginMsg({ text: data?.message || "Wrong username or password.", ok: false });
    }
  }

  async function doLogout() {
    await api("/api/admin/logout", { method: "POST" });
    setAuthed(false);
    setKeys([]);
  }

  function ago(iso: string | null): string {
    if (!iso) return "—";
    const s = Math.max(0, Math.floor((Date.now() - Date.parse(iso)) / 1000));
    if (s < 15) return "now";
    if (s < 60) return `${s}s ago`;
    if (s < 3600) return `${Math.floor(s / 60)}m ago`;
    if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
    return `${Math.floor(s / 86400)}d ago`;
  }

  async function createKey() {
    setCreateBusy(true);
    const { status, data } = await api<{ ok: boolean; key: KeyRow; message?: string }>(
      "/api/admin/keys",
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ duration_type: duration, hwid_lock: hwidLock }),
      },
    );
    setCreateBusy(false);
    if (status === 401) {
      setAuthed(false);
      return;
    }
    if (status !== 200 || !data?.ok) {
      showToast(data?.message || "Couldn't create the key", "err");
      return;
    }
    setLastKey(data.key.key_value);
    showToast("Key created", "ok");
    loadKeys(true);
  }

  async function copy(value: string) {
    try {
      await navigator.clipboard.writeText(value);
    } catch {
      const t = document.createElement("textarea");
      t.value = value;
      document.body.appendChild(t);
      t.select();
      try {
        document.execCommand("copy");
      } catch {
        /* noop */
      }
      document.body.removeChild(t);
    }
    showToast("Copied", "ok");
  }

  async function confirmModal() {
    if (!modal) return;
    setModalBusy(true);
    try {
      const row = modal.row;
      if (modal.kind === "delete") {
        const { status } = await api(`/api/admin/keys/${row.id}`, { method: "DELETE" });
        if (status === 200) {
          showToast("Key deleted", "ok");
          setKeys((ks) => ks.filter((k) => k.id !== row.id));
        } else if (status === 401) setAuthed(false);
        else showToast("Delete failed", "err");
      } else if (modal.kind === "disable" || modal.kind === "enable") {
        const disabled = modal.kind === "disable";
        const { status } = await api(`/api/admin/keys/${row.id}`, {
          method: "PATCH",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ disabled }),
        });
        if (status === 200) {
          showToast(disabled ? "Key disabled" : "Key enabled", "ok");
          loadKeys(true);
        } else if (status === 401) setAuthed(false);
        else showToast("Action failed", "err");
      } else if (modal.kind === "reset") {
        const { status } = await api(`/api/admin/keys/${row.id}`, {
          method: "PATCH",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ reset_hwid: true }),
        });
        if (status === 200) {
          showToast("HWID reset", "ok");
          loadKeys(true);
        } else if (status === 401) setAuthed(false);
        else showToast("Reset failed", "err");
      }
      setModal(null);
    } finally {
      setModalBusy(false);
    }
  }

  if (!ready) {
    return (
      <div className={styles.loginWrap}>
        <span className={styles.loginSub}>Loading…</span>
      </div>
    );
  }

  if (!authed) {
    return (
      <div className={styles.loginWrap}>
        <div className={styles.loginCard}>
          <div className={styles.loginHead}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={LOGO} alt="Astra X" className={styles.mark} />
            <span className={styles.wordmark}>
              astra&nbsp;<b>x</b>
            </span>
          </div>
          <h1 className={styles.loginTitle}>Sign in</h1>
          <p className={styles.loginSub}>Manage your keys.</p>

          <div className={styles.field}>
            <label htmlFor="u" className={styles.label}>
              Username
            </label>
            <input
              id="u"
              className={styles.input}
              autoComplete="username"
              value={loginUser}
              onChange={(e) => setLoginUser(e.target.value)}
              onKeyDown={(e) => e.key === "Enter" && doLogin()}
            />
          </div>
          <div className={styles.field}>
            <label htmlFor="p" className={styles.label}>
              Password
            </label>
            <input
              id="p"
              type="password"
              className={styles.input}
              autoComplete="current-password"
              value={loginPass}
              onChange={(e) => setLoginPass(e.target.value)}
              onKeyDown={(e) => e.key === "Enter" && doLogin()}
            />
          </div>
          <button
            type="button"
            className={`${styles.btn} ${styles.btnAccent}`}
            onClick={doLogin}
            disabled={loginBusy}
          >
            {loginBusy ? "Signing in…" : "Sign in"}
          </button>
          <div className={`${styles.msg} ${loginMsg.text ? (loginMsg.ok ? styles.ok : styles.err) : ""}`}>
            {loginMsg.text}
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className={styles.page}>
      <div className={styles.shell}>
        <div className={styles.topbar}>
          <div className={styles.brand}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={LOGO} alt="Astra X" className={styles.mark} />
            <span className={styles.wordmark}>
              astra&nbsp;<b>x</b>
            </span>
          </div>
          <div className={styles.topActions}>
            <span className={styles.count}>
              <b>{keys.length}</b> keys
            </span>
            <button type="button" className={styles.textBtn} onClick={() => loadKeys(false)}>
              Refresh
            </button>
            <button type="button" className={styles.textBtn} onClick={doLogout}>
              Sign out
            </button>
          </div>
        </div>

        <div className={styles.layout}>
          <nav className={styles.rail}>
            <button
              type="button"
              className={`${styles.railItem} ${tab === "keys" ? styles.railActive : ""}`}
              onClick={() => setTab("keys")}
            >
              Keys
            </button>
            <button
              type="button"
              className={`${styles.railItem} ${tab === "analytics" ? styles.railActive : ""}`}
              onClick={() => setTab("analytics")}
            >
              Analytics
            </button>
            <button
              type="button"
              className={`${styles.railItem} ${tab === "players" ? styles.railActive : ""}`}
              onClick={() => setTab("players")}
            >
              Players
            </button>
          </nav>

          <div className={styles.main}>
            {tab === "keys" ? (
              <div className={styles.grid}>
                <div>
                  <h2 className={styles.sectionTitle}>New key</h2>
                  <div className={styles.createRow}>
                    <div>
                      <label htmlFor="dur" className={styles.label}>
                        Duration
                      </label>
                      <select
                        id="dur"
                        className={styles.select}
                        value={duration}
                        onChange={(e) => setDuration(e.target.value)}
                      >
                        <option value="1d">1 day</option>
                        <option value="3d">3 days</option>
                        <option value="7d">7 days</option>
                        <option value="14d">14 days</option>
                        <option value="30d">30 days</option>
                        <option value="lifetime">Lifetime</option>
                        <option value="admin">Admin</option>
                      </select>
                    </div>

                    <button
                      type="button"
                      className={styles.toggleRow}
                      onClick={() => setHwidLock((v) => !v)}
                      aria-pressed={hwidLock}
                    >
                      <span>
                        <span className={styles.toggleTitle}>HWID lock</span>
                        <span className={styles.toggleHint}>
                          {hwidLock
                            ? "Locks to the first device that uses it."
                            : "Anyone can use it until it expires."}
                        </span>
                      </span>
                      <span className={`${styles.switch} ${hwidLock ? styles.switchOn : ""}`}>
                        <span className={styles.knob} />
                      </span>
                    </button>

                    <button
                      type="button"
                      className={`${styles.btn} ${styles.btnAccent}`}
                      onClick={createKey}
                      disabled={createBusy}
                    >
                      {createBusy ? "Creating…" : "Create key"}
                    </button>
                  </div>

                  <div className={styles.lastKey}>
                    <label className={styles.label}>Last created</label>
                    <div className={`${styles.lastKeyVal} ${lastKey ? "" : styles.empty}`}>
                      <span>{lastKey || "Nothing yet"}</span>
                      {lastKey ? (
                        <button type="button" className={styles.miniCopy} onClick={() => copy(lastKey)}>
                          Copy
                        </button>
                      ) : null}
                    </div>
                  </div>

                  <div className={styles.stats}>
                    <div className={styles.stat}>
                      <div className={styles.statNum}>{keyStats.total}</div>
                      <div className={styles.statLabel}>Total</div>
                    </div>
                    <div className={styles.stat}>
                      <div className={`${styles.statNum} ${styles.accent}`}>{keyStats.active}</div>
                      <div className={styles.statLabel}>In use</div>
                    </div>
                    <div className={styles.stat}>
                      <div className={styles.statNum}>{keyStats.unused}</div>
                      <div className={styles.statLabel}>Unused</div>
                    </div>
                    <div className={styles.stat}>
                      <div className={styles.statNum}>{keyStats.expired}</div>
                      <div className={styles.statLabel}>Expired</div>
                    </div>
                  </div>
                </div>

                <div>
                  <div className={styles.tableHead}>
                    <h2 className={styles.sectionTitle} style={{ margin: 0 }}>
                      Keys
                    </h2>
                    <div className={styles.search}>
                      <input
                        className={styles.input}
                        placeholder="Search key, device, player…"
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                      />
                    </div>
                  </div>

                  <div className={styles.tableWrap}>
                    <table>
                      <thead>
                        <tr>
                          <th>Key</th>
                          <th>Status</th>
                          <th>Duration</th>
                          <th>Expires</th>
                          <th>Device</th>
                          <th>Player</th>
                          <th style={{ textAlign: "right" }}>Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        {filtered.length === 0 ? (
                          <tr>
                            <td colSpan={7}>
                              <div className={styles.empty}>
                                {keys.length === 0
                                  ? "No keys yet. Create one to get started."
                                  : "Nothing matches that search."}
                              </div>
                            </td>
                          </tr>
                        ) : (
                          filtered.map((k) => {
                            const st = k.effective_status;
                            const open = k.hwid_lock === false;
                            const expires = k.expires_at
                              ? fmt(k.expires_at)
                              : k.duration_type === "lifetime" || k.duration_type === "admin"
                                ? "Never"
                                : "Not started";
                            return (
                              <tr key={k.id}>
                                <td>
                                  <span className={styles.keyCell}>
                                    <span className={styles.keyCellText}>{k.key_value}</span>
                                    <button
                                      type="button"
                                      className={styles.rowCopy}
                                      onClick={() => copy(k.key_value)}
                                    >
                                      Copy
                                    </button>
                                  </span>
                                </td>
                                <td>
                                  <span className={`${styles.status} ${styles[st]}`}>
                                    <span className={styles.dot} />
                                    {st}
                                  </span>
                                </td>
                                <td className={styles.muted}>
                                  {DURATION_LABELS[k.duration_type || ""] || k.duration_type || "—"}
                                </td>
                                <td className={styles.small}>{expires}</td>
                                <td className={styles.muted}>
                                  {open ? (
                                    <span className={styles.openTag}>No lock</span>
                                  ) : k.hwid ? (
                                    k.hwid.length > 20
                                      ? `${k.hwid.slice(0, 8)}…${k.hwid.slice(-6)}`
                                      : k.hwid
                                  ) : (
                                    "—"
                                  )}
                                </td>
                                <td className={styles.muted}>
                                  {k.roblox_username
                                    ? `${k.roblox_username} (${k.roblox_user_id})`
                                    : "—"}
                                </td>
                                <td>
                                  <div className={styles.rowActions}>
                                    {k.disabled_at ? (
                                      <button
                                        type="button"
                                        className={styles.act}
                                        onClick={() => setModal({ kind: "enable", row: k })}
                                      >
                                        Enable
                                      </button>
                                    ) : (
                                      <button
                                        type="button"
                                        className={styles.act}
                                        onClick={() => setModal({ kind: "disable", row: k })}
                                      >
                                        Disable
                                      </button>
                                    )}
                                    {!open && k.hwid ? (
                                      <button
                                        type="button"
                                        className={styles.act}
                                        onClick={() => setModal({ kind: "reset", row: k })}
                                      >
                                        Reset HWID
                                      </button>
                                    ) : null}
                                    <button
                                      type="button"
                                      className={`${styles.act} ${styles.danger}`}
                                      onClick={() => setModal({ kind: "delete", row: k })}
                                    >
                                      Delete
                                    </button>
                                  </div>
                                </td>
                              </tr>
                            );
                          })
                        )}
                      </tbody>
                    </table>
                  </div>
                </div>
              </div>
            ) : tab === "analytics" ? (
              <div>
                <div className={styles.analyticsTop}>
                  <div>
                    <h2 className={styles.sectionTitle} style={{ margin: 0 }}>
                      Keys generated
                    </h2>
                    <p className={styles.analyticsSub}>
                      Keys handed out through the key system. Updates live.
                    </p>
                  </div>
                  <div className={styles.segmented}>
                    {RANGES.map((r) => (
                      <button
                        key={r.id}
                        type="button"
                        className={`${styles.segBtn} ${range === r.id ? styles.segActive : ""}`}
                        onClick={() => setRange(r.id)}
                      >
                        {r.label}
                      </button>
                    ))}
                  </div>
                </div>

                <div className={styles.kpis}>
                  <div className={styles.kpi}>
                    <div className={styles.kpiNum}>{kpis.last24}</div>
                    <div className={styles.kpiLabel}>Last 24 hours</div>
                  </div>
                  <div className={styles.kpi}>
                    <div className={styles.kpiNum}>{kpis.last7}</div>
                    <div className={styles.kpiLabel}>Last 7 days</div>
                  </div>
                  <div className={styles.kpi}>
                    <div className={styles.kpiNum}>{kpis.perDay}</div>
                    <div className={styles.kpiLabel}>Avg / day</div>
                  </div>
                  <div className={styles.kpi}>
                    <div className={styles.kpiNum}>{kpis.systemTotal}</div>
                    <div className={styles.kpiLabel}>All time</div>
                  </div>
                </div>

                <div className={styles.chartCard}>
                  <GrowthChart points={chartData} />
                </div>
              </div>
            ) : (
              <div>
                <div className={styles.analyticsTop}>
                  <div>
                    <h2 className={styles.sectionTitle} style={{ margin: 0 }}>
                      Live players
                    </h2>
                    <p className={styles.analyticsSub}>
                      Everyone running the script right now. Updates live.
                    </p>
                  </div>
                  <button
                    type="button"
                    className={styles.textBtn}
                    onClick={() => loadPlayers()}
                  >
                    Refresh
                  </button>
                </div>

                <div className={styles.kpis}>
                  <div className={styles.kpi}>
                    <div className={styles.kpiNum}>{players.length}</div>
                    <div className={styles.kpiLabel}>Online now</div>
                  </div>
                  <div className={styles.kpi}>
                    <div className={styles.kpiNum}>{totalSeen}</div>
                    <div className={styles.kpiLabel}>Seen total</div>
                  </div>
                </div>

                <div className={styles.tableWrap}>
                  <table>
                    <thead>
                      <tr>
                        <th>Player</th>
                        <th>Game</th>
                        <th>Last seen</th>
                      </tr>
                    </thead>
                    <tbody>
                      {players.length === 0 ? (
                        <tr>
                          <td colSpan={3}>
                            <div className={styles.empty}>
                              Nobody is running the script right now.
                            </div>
                          </td>
                        </tr>
                      ) : (
                        players.map((p) => (
                          <tr key={p.user_id}>
                            <td>
                              <span style={{ display: "inline-flex", alignItems: "center", gap: 8 }}>
                                <span className={styles.dot} style={{ background: "#4ade80" }} />
                                <span>
                                  <b>{p.display_name || p.username}</b>
                                  <span className={styles.muted}>
                                    {" "}
                                    ({p.username} · {p.user_id})
                                  </span>
                                </span>
                              </span>
                            </td>
                            <td className={styles.muted}>
                              {p.place_name || p.place_id || "—"}
                            </td>
                            <td className={styles.small}>{ago(p.last_seen)}</td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>
            )}
          </div>
        </div>
      </div>

      <div
        className={`${styles.toast} ${toast ? styles.show : ""} ${
          toast?.kind === "err" ? styles.err : ""
        }`}
      >
        {toast?.text}
      </div>

      <div
        className={`${styles.overlay} ${modal ? styles.show : ""}`}
        onClick={(e) => {
          if (e.target === e.currentTarget) setModal(null);
        }}
      >
        {modal ? (
          <div className={styles.modal} role="dialog" aria-modal="true">
            <div className={styles.modalBody}>
              <h3 className={styles.modalTitle}>
                {modal.kind === "delete"
                  ? "Delete this key?"
                  : modal.kind === "disable"
                    ? "Disable this key?"
                    : modal.kind === "enable"
                      ? "Enable this key?"
                      : "Reset this key's HWID?"}
              </h3>
              <p className={styles.modalText}>
                {modal.kind === "delete"
                  ? "It's gone for good and stops working right away."
                  : modal.kind === "disable"
                    ? "It stays in the list but stops working until you enable it again."
                    : modal.kind === "enable"
                      ? "It starts working again. If its time is up, it'll show as expired."
                      : "Clears the device lock. The key rebinds to whoever uses it next, within the time it has left."}
              </p>
              <div className={styles.modalKey}>{modal.row.key_value}</div>
              <div className={styles.modalActions}>
                <button
                  type="button"
                  className={`${styles.btn} ${styles.btnGhost}`}
                  onClick={() => setModal(null)}
                  disabled={modalBusy}
                >
                  Cancel
                </button>
                <button
                  type="button"
                  className={`${styles.btn} ${modal.kind === "delete" ? styles.btnDanger : styles.btnAccent}`}
                  onClick={confirmModal}
                  disabled={modalBusy}
                >
                  {modal.kind === "delete"
                    ? "Delete"
                    : modal.kind === "disable"
                      ? "Disable"
                      : modal.kind === "enable"
                        ? "Enable"
                        : "Reset HWID"}
                </button>
              </div>
            </div>
          </div>
        ) : null}
      </div>
    </div>
  );
}
