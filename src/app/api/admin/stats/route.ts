import { NextResponse } from "next/server";
import { requireAdmin, unauthorized } from "@/libs/admin";
import { getKeyGenStats } from "@/libs/stats";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET(): Promise<NextResponse> {
  const sb = await requireAdmin();
  if (!sb) return unauthorized();
  const stats = await getKeyGenStats();
  return NextResponse.json(stats);
}
