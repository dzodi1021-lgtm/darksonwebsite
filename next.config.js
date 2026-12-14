const JavaScriptObfuscator = require("webpack-obfuscator");

/** @type {import('next').NextConfig} */
const nextConfig = {
  allowedDevOrigins: ["localhost", "127.0.0.1", "*.preview.same-app.com"],
  devIndicators: false,
  productionBrowserSourceMaps: false,
  poweredByHeader: false,
  // Make sure the raw .lua scripts are bundled into the serverless
  // functions that serve them (fs.readFileSync needs them at runtime).
  outputFileTracingIncludes: {
    "/api/loader": ["./src/scripts/main.lua"],
    "/api/afterburn": ["./src/scripts/afterburn.lua"],
    "/api/drivingempire": ["./src/scripts/drivingempire.lua"],
    "/api/f9f8cd63049ed6237566cc230aae539b3968134d2448d9b9e0c3f16ad5504cda": [
      "./src/scripts/runaways.lua",
    ],
  },
  images: {
    unoptimized: true,
    domains: [
      "source.unsplash.com",
      "images.unsplash.com",
      "ext.same-assets.com",
      "ugc.same-assets.com",
      "i.postimg.cc",
    ],
    remotePatterns: [
      { protocol: "https", hostname: "source.unsplash.com", pathname: "/**" },
      { protocol: "https", hostname: "images.unsplash.com", pathname: "/**" },
      { protocol: "https", hostname: "ext.same-assets.com", pathname: "/**" },
      { protocol: "https", hostname: "ugc.same-assets.com", pathname: "/**" },
      { protocol: "https", hostname: "i.postimg.cc", pathname: "/**" },
    ],
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "X-Frame-Options", value: "DENY" },
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
        ],
      },
      {
        source: "/api/:path*",
        headers: [
          { key: "Cache-Control", value: "no-store, max-age=0" },
        ],
      },
    ];
  },
  webpack: (config, { dev, isServer }) => {
    if (!dev && !isServer) {
      config.plugins.push(
        new JavaScriptObfuscator(
          {
            compact: true,
            controlFlowFlattening: false,
            deadCodeInjection: false,
            debugProtection: false,
            disableConsoleOutput: true,
            identifierNamesGenerator: "hexadecimal",
            renameGlobals: false,
            rotateStringArray: true,
            selfDefending: false,
            simplify: true,
            splitStrings: false,
            stringArray: true,
            stringArrayCallsTransform: true,
            stringArrayEncoding: ["base64"],
            stringArrayThreshold: 0.75,
            transformObjectKeys: true,
            unicodeEscapeSequence: false,
          },
          [
            "**/framework-*.js",
            "**/main-*.js",
            "**/webpack-*.js",
            "**/polyfills-*.js",
          ],
        ),
      );
    }
    return config;
  },
};

module.exports = nextConfig;
