import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";

const APEX = "darkson.xyz";

/**
 * Both hosts are attached to the Worker as custom domains, so the redirect
 * lives here rather than in a Cloudflare zone rule: one Worker owns both
 * hostnames and www collapses to the apex with a 301.
 */
export function middleware(req: NextRequest) {
  const host = (req.headers.get("host") || "").toLowerCase();
  if (host === `www.${APEX}`) {
    const url = new URL(req.url);
    url.protocol = "https:";
    url.hostname = APEX;
    url.port = "";
    return NextResponse.redirect(url, 301);
  }
  return NextResponse.next();
}

export const config = {
  matcher: "/:path*",
};
