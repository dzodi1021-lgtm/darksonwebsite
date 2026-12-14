import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/libs/supabase";
import { getClientIp } from "@/libs/ip";
import { rateLimit } from "@/libs/rate-limit";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

interface HeartbeatPayload {
  userId?: string | number;
  username?: string;
  displayName?: string;
  placeId?: string | number;
  placeName?: string;
}

/**
 * Usage ping. Every script user pings it every few seconds so the dashboard
 * can show who is running the script. It stores nothing but that presence.
 */
export async function POST(req: NextRequest): Promise<NextResponse> {
  let body: HeartbeatPayload;
  try {
    body = (await req.json()) as HeartbeatPayload;
  } catch {
    return NextResponse.json({ ok: false }, { status: 400 });
  }

  const userId = Number(body.userId || 0);
  if (!userId || userId > 9e15) {
    return NextResponse.json({ ok: false }, { status: 400 });
  }

  const ip = getClientIp(req);
  // per-account limit (one client beats every 6s) with a generous NAT cap
  const perUser = await rateLimit({
    bucket: "bot-hb-user",
    ip: `u:${userId}`,
    limit: 60,
    windowSec: 60,
  });
  const perIp = await rateLimit({ bucket: "bot-hb", ip, limit: 300, windowSec: 60 });
  if (!perUser.ok || !perIp.ok) {
    return NextResponse.json({ ok: false }, { status: 429 });
  }

  const row = {
    user_id: userId,
    username: String(body.username || "").slice(0, 64) || null,
    display_name: String(body.displayName || "").slice(0, 64) || null,
    place_id: Number(body.placeId || 0) || null,
    place_name: String(body.placeName || "").slice(0, 96) || null,
    last_seen: new Date().toISOString(),
  };

  const { error } = await supabaseAdmin()
    .from("bot_players")
    .upsert(row, { onConflict: "user_id" });
  if (error) return NextResponse.json({ ok: false }, { status: 500 });

  return NextResponse.json({ ok: true });
}
