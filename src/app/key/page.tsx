import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { supabaseAdmin } from "@/libs/supabase";
import { verifyWorkinkToken } from "@/libs/workink";
import { generateKey } from "@/libs/keys";
import { sweepExpiredKeys } from "@/libs/sweep";
import { recordKeyGen } from "@/libs/stats";
import { getClientIp, sameSourceIp, sha256Hex } from "@/libs/ip";
import type { NextRequest } from "next/server";
import { Shell } from "./Shell";
import { BypassScreen, StepScreen } from "./StepScreen";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";

const FLOW_TTL_MS = 30 * 60 * 1000;

function pickToken(sp: Record<string, string | string[] | undefined>): string {
  const raw = sp.wk ?? sp.hash ?? sp.t ?? "";
  const first = Array.isArray(raw) ? raw[0] : raw;
  return String(first || "").trim();
}

async function getFlow(ipHash: string) {
  const sb = supabaseAdmin();
  const { data, error } = await sb
    .from("key_flows")
    .select("*")
    .eq("ip_hash", ipHash)
    .limit(1);
  if (error || !data || data.length === 0) return null;
  return data[0] as {
    ip_hash: string;
    stage: number;
    expires_at: string;
    updated_at: string;
  };
}

async function saveFlow(ipHash: string, stage: number) {
  const sb = supabaseAdmin();
  const expiresAt = new Date(Date.now() + FLOW_TTL_MS).toISOString();
  await sb.from("key_flows").upsert(
    [
      {
        ip_hash: ipHash,
        stage,
        expires_at: expiresAt,
        updated_at: new Date().toISOString(),
      },
    ],
    { onConflict: "ip_hash" },
  );
}

async function dropFlow(ipHash: string) {
  const sb = supabaseAdmin();
  await sb.from("key_flows").delete().eq("ip_hash", ipHash);
}

function blocked() {
  return (
    <Shell>
      <BypassScreen />
    </Shell>
  );
}

export default async function KeyPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const sp = await searchParams;
  const h = await headers();

  const headerCarrier = {
    headers: {
      get: (name: string) => h.get(name),
    } as unknown as NextRequest["headers"],
  };

  const ip = getClientIp(headerCarrier as unknown as NextRequest);
  const ipHash = sha256Hex(ip);

  const stepRaw = sp.step;
  const stepStr = Array.isArray(stepRaw) ? stepRaw[0] : stepRaw;
  let step = parseInt(String(stepStr || "0"), 10);
  if (Number.isNaN(step) || step < 0) step = 0;
  if (step > 2) step = 2;

  const token = pickToken(sp);

  // -------- STEP 0 --------
  if (step === 0) {
    return (
      <Shell intro>
        <StepScreen
          title="Get your key"
          lede="One quick verification and your 24-hour key is ready. It locks to your device, so you only do this once per machine."
          progress={0}
          showGuide
          button={{ href: "/key/goto-step1", text: "Get my key", accent: true }}
        />
      </Shell>
    );
  }

  // -------- STEP 1 --------
  if (step === 1) {
    if (token) {
      const checked = await verifyWorkinkToken({
        token,
        expectedLinkId: process.env.WORKINK_STEP1_LINK_ID,
        clientIp: ip,
        deleteToken: true,
      });
      if (!checked.ok) return blocked();
      if (checked.info?.byIp && !sameSourceIp(ip, String(checked.info.byIp))) {
        return blocked();
      }
      await saveFlow(ipHash, 1);
      redirect("/key?step=1");
    }

    const flow = await getFlow(ipHash);
    if (!flow || flow.stage !== 1 || new Date(flow.expires_at) < new Date()) {
      return blocked();
    }

    return (
      <Shell>
        <StepScreen
          title="Halfway there"
          lede="One more quick verification and your key unlocks."
          progress={1}
          button={{
            href: "/key/goto-step2",
            text: "Continue",
            accent: true,
          }}
        />
      </Shell>
    );
  }

  // -------- STEP 2 --------
  const flow = await getFlow(ipHash);
  if (!flow || flow.stage !== 1 || new Date(flow.expires_at) < new Date()) {
    return blocked();
  }
  if (!token) return blocked();

  const checked = await verifyWorkinkToken({
    token,
    expectedLinkId: process.env.WORKINK_STEP2_LINK_ID,
    clientIp: ip,
    deleteToken: true,
  });
  if (!checked.ok) return blocked();
  if (checked.info?.byIp && !sameSourceIp(ip, String(checked.info.byIp))) {
    return blocked();
  }

  const sb = supabaseAdmin();

  // Opportunistic cleanup: trim expired keys whenever a new one is minted,
  // so storage stays bounded even if the dashboard is never opened.
  await sweepExpiredKeys();

  let finalKey = "";
  for (let i = 0; i < 10; i++) {
    const candidate = generateKey();
    const { data: exists, error } = await sb
      .from("keys")
      .select("id")
      .eq("key_value", candidate)
      .limit(1);
    if (error) return blocked();
    if (!exists || exists.length === 0) {
      finalKey = candidate;
      break;
    }
  }
  if (!finalKey) return blocked();

  const { error: insertErr } = await sb
    .from("keys")
    .insert([{ key_value: finalKey, duration_type: "1d", source: "system", hwid_lock: true }]);
  if (insertErr) return blocked();

  await recordKeyGen();
  await dropFlow(ipHash);

  return (
    <Shell>
      <StepScreen
        title="You're in"
        lede="Here's your key. Copy it and paste it into the script to unlock it."
        progress={2}
        keyValue={finalKey}
      />
    </Shell>
  );
}
