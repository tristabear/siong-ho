import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Produces a minimal .next/standalone directory (a small server.js plus
  // only the node_modules files actually needed at runtime) so the Fly.io
  // image doesn't have to ship the full node_modules tree.
  output: "standalone",

  // The floating dev badge sits on top of the export buttons on a phone
  // viewport, which makes the toolbar awkward to test and use.
  devIndicators: false,

  // The point of this app is to use it from a phone that isn't necessarily
  // on the same network, via Tailscale or the LAN. Without this, dev blocks
  // cross-origin requests for /_next resources and the page loads without
  // styles or JavaScript.
  allowedDevOrigins: [
    "192.168.0.222", // home Wi-Fi
    "100.116.137.21", // Tailscale address (tristas-imac)
    "*.local",
  ],
};

export default nextConfig;
