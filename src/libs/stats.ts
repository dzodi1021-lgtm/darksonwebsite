import { supabaseAdmin } from "./supabase";

export interface GenBucket {
  bucket: string; // UTC hour, "YYYY-MM-DDTHH"
  count: number;
}

/**
 * Records one key-system generation into a tiny hourly counter table, so
 * the analytics history survives even after the actual key rows are
 * deleted on expiry. One row per hour (~24/day) — negligible storage.
 */
export async function recordKeyGen(): Promise<void> {
  try {
    const sb = supabaseAdmin();
    const b = new Date().toISOString().slice(0, 13); // e.g. 2026-10-18T15
    await sb.rpc("bump_key_gen", { b });
  } catch {
    /* analytics is best-effort, never block key issuance */
  }
}

export async function getKeyGenStats(): Promise<GenBucket[]> {
  const sb = supabaseAdmin();
  const { data, error } = await sb
    .from("key_gen_stats")
    .select("bucket, count")
    .order("bucket", { ascending: true });
  if (error || !data) return [];
  return data as GenBucket[];
}
