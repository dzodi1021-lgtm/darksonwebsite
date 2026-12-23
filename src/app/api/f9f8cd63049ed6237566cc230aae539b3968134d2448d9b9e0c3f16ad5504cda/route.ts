import { NextRequest, NextResponse } from "next/server";
import { looksLikeBrowser, protectedPage, readScript } from "@/libs/scriptServe";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

// The payload (runaways.lua). Obscure path is the only gate: browsers get
// the protected page, executors (GET or POST) get the raw script.
function serve(): NextResponse {
  return new NextResponse(readScript("runaways"), {
    status: 200,
    headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" },
  });
}

export async function GET(req: NextRequest): Promise<NextResponse> {
  if (looksLikeBrowser(req.headers)) {
    return new NextResponse(protectedPage(), {
      status: 200,
      headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
    });
  }
  return serve();
}

export async function POST(_req: NextRequest): Promise<NextResponse> {
  return serve();
}
