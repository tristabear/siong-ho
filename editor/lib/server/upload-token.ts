import "server-only";
import crypto from "node:crypto";

// The browser uploads video directly to the pipeline service now (see
// UploadPanel.tsx) — relaying the whole file through this Next.js server
// was the actual cause of repeated production upload failures: Fly.io's
// inter-app "backhaul" relay was dropping large streamed request bodies
// between the two apps. The browser can never hold the long-lived
// PIPELINE_SHARED_SECRET (anyone could read it from devtools and hit the
// pipeline directly, bypassing rate limiting), so this mints a short-lived,
// single-purpose, HMAC-signed token instead — verified pipeline-side in
// service/auth.py's verify_upload_token, which must stay byte-for-byte
// compatible with the encoding here.
const TOKEN_TTL_MS = 5 * 60_000;

export function signUploadToken(payload: Record<string, unknown>, secret: string): string {
  const body = { ...payload, exp: Date.now() + TOKEN_TTL_MS };
  const bodyB64 = Buffer.from(JSON.stringify(body)).toString("base64url");
  const signature = crypto.createHmac("sha256", secret).update(bodyB64).digest("base64url");
  return `${bodyB64}.${signature}`;
}
