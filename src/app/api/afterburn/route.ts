import { NextRequest, NextResponse } from "next/server";
import { looksLikeBrowser, protectedPage, readScript } from "@/libs/scriptServe";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

// The Afterburn script. Browsers get the same protected page as the loader.
export async function GET(req: NextRequest): Promise<NextResponse> {
  if (looksLikeBrowser(req.headers)) {
    return new NextResponse(protectedPage(), {
      status: 200,
      headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
    });
  }
  return new NextResponse(readScript("afterburn"), {
    status: 200,
    headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" },
  });
}
