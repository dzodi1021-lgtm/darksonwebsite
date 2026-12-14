"use client";

import { useEffect, useId, useMemo, useRef, useState } from "react";
import styles from "./dash.module.css";

export interface ChartPoint {
  /** tooltip label, e.g. "Oct 18" or "3 PM" */
  label: string;
  value: number;
}

const ACCENT = "#7c93ff";

function niceMax(v: number): number {
  if (v <= 5) return 5;
  const pow = Math.pow(10, Math.floor(Math.log10(v)));
  const n = v / pow;
  const step = n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10;
  return step * pow;
}

export function GrowthChart({ points }: { points: ChartPoint[] }) {
  const wrapRef = useRef<HTMLDivElement>(null);
  const [w, setW] = useState(760);
  const h = 280;
  const padL = 36;
  const padR = 16;
  const padT = 18;
  const padB = 30;
  const gid = useId().replace(/:/g, "");
  const [hover, setHover] = useState<number | null>(null);

  useEffect(() => {
    const el = wrapRef.current;
    if (!el) return;
    const ro = new ResizeObserver((entries) => {
      setW(Math.max(280, entries[0].contentRect.width));
    });
    ro.observe(el);
    setW(Math.max(280, el.clientWidth));
    return () => ro.disconnect();
  }, []);

  const max = useMemo(
    () => niceMax(Math.max(1, ...points.map((p) => p.value))),
    [points],
  );
  const n = points.length;
  const plotW = w - padL - padR;
  const plotH = h - padT - padB;

  const xAt = (i: number) =>
    padL + (n <= 1 ? plotW / 2 : (i / (n - 1)) * plotW);
  const yAt = (v: number) => padT + plotH - (v / max) * plotH;

  const linePath = useMemo(() => {
    if (n === 0) return "";
    return points.map((p, i) => `${i === 0 ? "M" : "L"} ${xAt(i).toFixed(1)} ${yAt(p.value).toFixed(1)}`).join(" ");
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [points, w, max]);

  const areaPath = useMemo(() => {
    if (n === 0) return "";
    const base = padT + plotH;
    return (
      `M ${xAt(0).toFixed(1)} ${base.toFixed(1)} ` +
      points.map((p, i) => `L ${xAt(i).toFixed(1)} ${yAt(p.value).toFixed(1)}`).join(" ") +
      ` L ${xAt(n - 1).toFixed(1)} ${base.toFixed(1)} Z`
    );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [points, w, max]);

  // horizontal gridlines at 0, ¼, ½, ¾, max
  const yTicks = [0, 0.25, 0.5, 0.75, 1].map((f) => ({
    v: Math.round(max * f),
    y: yAt(max * f),
  }));

  // a few x labels, evenly spaced
  const xLabelIdx = useMemo(() => {
    if (n <= 1) return [0];
    const want = Math.min(6, n);
    const step = (n - 1) / (want - 1);
    const set = new Set<number>();
    for (let i = 0; i < want; i++) set.add(Math.round(i * step));
    return [...set].sort((a, b) => a - b);
  }, [n]);

  function onMove(e: React.MouseEvent) {
    const el = wrapRef.current;
    if (!el || n === 0) return;
    const rect = el.getBoundingClientRect();
    const mx = e.clientX - rect.left;
    const rel = Math.min(1, Math.max(0, (mx - padL) / plotW));
    const idx = Math.round(rel * (n - 1));
    setHover(Math.min(n - 1, Math.max(0, idx)));
  }

  const total = useMemo(() => points.reduce((s, p) => s + p.value, 0), [points]);

  const hx = hover != null ? xAt(hover) : 0;
  const hy = hover != null ? yAt(points[hover].value) : 0;
  const tipLeft = n > 1 ? (hx / w) * 100 : 50;

  return (
    <div className={styles.chartWrap} ref={wrapRef}>
      <svg
        className={styles.chartSvg}
        width={w}
        height={h}
        viewBox={`0 0 ${w} ${h}`}
        onMouseMove={onMove}
        onMouseLeave={() => setHover(null)}
      >
        <defs>
          <linearGradient id={`g-${gid}`} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor={ACCENT} stopOpacity="0.26" />
            <stop offset="100%" stopColor={ACCENT} stopOpacity="0" />
          </linearGradient>
        </defs>

        {yTicks.map((t, i) => (
          <g key={i}>
            <line
              x1={padL}
              y1={t.y}
              x2={w - padR}
              y2={t.y}
              stroke="#1c212b"
              strokeWidth="1"
            />
            <text x={padL - 8} y={t.y + 3} textAnchor="end" className={styles.chartAxis}>
              {t.v}
            </text>
          </g>
        ))}

        {xLabelIdx.map((i) => (
          <text key={i} x={xAt(i)} y={h - 10} textAnchor="middle" className={styles.chartAxis}>
            {points[i]?.label ?? ""}
          </text>
        ))}

        {areaPath ? <path d={areaPath} fill={`url(#g-${gid})`} /> : null}
        {linePath ? (
          <path d={linePath} fill="none" stroke={ACCENT} strokeWidth="2" strokeLinejoin="round" strokeLinecap="round" />
        ) : null}

        {hover != null ? (
          <g>
            <line x1={hx} y1={padT} x2={hx} y2={padT + plotH} stroke="#333a48" strokeWidth="1" />
            <circle cx={hx} cy={hy} r="4.5" fill={ACCENT} stroke="#0b0d12" strokeWidth="2" />
          </g>
        ) : null}
      </svg>

      {hover != null ? (
        <div
          className={styles.chartTip}
          style={{
            left: `${tipLeft}%`,
            transform: `translate(-50%, 0)`,
            top: 6,
          }}
        >
          <div className={styles.chartTipVal}>
            {points[hover].value} {points[hover].value === 1 ? "key" : "keys"}
          </div>
          <div className={styles.chartTipLabel}>{points[hover].label}</div>
        </div>
      ) : null}

      <div className={styles.chartTotal}>{total} total in range</div>
    </div>
  );
}
