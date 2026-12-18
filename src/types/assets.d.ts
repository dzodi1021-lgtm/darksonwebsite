// Lua payloads are inlined into the bundle by webpack's `asset/source` rule
// (see next.config.js). Importing one yields the file contents as a string,
// which is what lets the API routes run on Cloudflare Workers — there is no
// filesystem there, so fs.readFileSync cannot be used at runtime.
declare module "*.lua" {
  const content: string;
  export default content;
}
