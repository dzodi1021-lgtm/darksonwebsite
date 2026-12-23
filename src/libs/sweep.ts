import { supabaseAdmin } from "./supabase";

/**
 * Deletes every key whose `expires_at` is in the past, freeing Supabase
 * storage. Unused keys (no expires_at), lifetime and admin keys are never
 * touched — only keys whose time has actually run out.
 *
 * Called on dashboard load, on every new key the key system mints, and
 * whenever an expired key is validated, so cleanup happens even without
 * the dashboard open.
 */
export async function sweepExpiredKeys(): Promise<{ deleted: number }> {
  const sb = supabaseAdmin();
  const nowIso = new Date().toISOString();

  const { data, error } = await sb
    .from("keys")
    .delete()
    .lt("expires_at", nowIso)
    .not("expires_at", "is", null)
    .select("id");

  if (error) return { deleted: 0 };
  return { deleted: Array.isArray(data) ? data.length : 0 };
}

/**
 * Cleans up abandoned flow rows / expired admin sessions. Called by the
 * cron so nothing accumulates forever.
 */
export async function sweepStaleRows(): Promise<void> {
  const sb = supabaseAdmin();
  const nowIso = new Date().toISOString();
  await Promise.allSettled([
    sb.from("key_flows").delete().lt("expires_at", nowIso),
    sb.from("admin_sessions").delete().lt("expires_at", nowIso),
    sb
      .from("rate_hits")
      .delete()
      .lt("created_at", new Date(Date.now() - 24 * 3600 * 1000).toISOString()),
  ]);
}
