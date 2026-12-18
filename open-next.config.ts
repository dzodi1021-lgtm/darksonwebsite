import { defineCloudflareConfig } from "@opennextjs/cloudflare";

// No incremental cache: every API route is force-dynamic and the pages are
// either static at build time or client-rendered, so R2 + ISR would be dead
// weight. Add r2IncrementalCache here the day real revalidation is needed.
export default defineCloudflareConfig({});
