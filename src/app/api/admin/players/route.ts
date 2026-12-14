import { NextResponse } from "next/server";
import { requireAdmin, unauthorized } from "@/libs/admin";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

/** A player counts as online if it pinged within this window. */
const ONLINE_WINDOW_MS = 20_000;

/**
 * Live script users for the dashboard stats: only players seen in the last
 * few seconds, plus the total number of players ever seen.
 */
export async function GET(): Promise<NextResponse> {
  const sb = await requireAdmin();
  if (!sb) return unauthorized();

  const cutoff = new Date(Date.now() - ONLINE_WINDOW_MS).toISOString();

  const { data, error } = await sb
    .from("bot_players")
    .select("user_id, username, display_name, place_id, place_name, last_seen")
    .gte("last_seen", cutoff)
    .order("last_seen", { ascending: false })
    .limit(500);

  if (error) return NextResponse.json({ ok: false, message: "DB error" }, { status: 500 });

  const { count } = await sb
    .from("bot_players")
    .select("user_id", { count: "exact", head: true });

  return NextResponse.json({
    ok: true,
    total: count || 0,
    players: data || [],
  });
}
