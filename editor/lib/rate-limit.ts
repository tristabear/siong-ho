import "server-only";

import { Ratelimit } from "@upstash/ratelimit";
import { Redis } from "@upstash/redis";

const redis =
  process.env.UPSTASH_REDIS_REST_URL && process.env.UPSTASH_REDIS_REST_TOKEN
    ? new Redis({
        url: process.env.UPSTASH_REDIS_REST_URL,
        token: process.env.UPSTASH_REDIS_REST_TOKEN,
      })
    : null;

// 3 pipeline starts per IP per hour — conservative starting point per the
// design spec, meant to be tuned against real usage rather than guessed
// precisely up front.
const ratelimit = redis
  ? new Ratelimit({ redis, limiter: Ratelimit.slidingWindow(3, "1 h"), prefix: "caption-tool/pipeline" })
  : null;

export async function checkRateLimit(
  request: Request
): Promise<{ success: boolean; retryAfterSeconds?: number }> {
  if (!ratelimit) {
    // Not configured (e.g. local dev without Upstash credentials) — don't
    // block local development on a production-only dependency.
    return { success: true };
  }
  const ip =
    request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    request.headers.get("x-real-ip") ||
    "unknown";
  try {
    const { success, reset } = await ratelimit.limit(ip);
    if (success) return { success: true };
    const retryAfterSeconds = Math.max(0, Math.ceil((reset - Date.now()) / 1000));
    return { success: false, retryAfterSeconds };
  } catch (err) {
    // Upstash itself being down (network blip, timeout) must not take the
    // whole upload pipeline down with it — per DECISIONS.md #7, the app
    // stays usable without a hard external dependency gating the core
    // feature. Fail open and just log it so an outage is visible without
    // blocking uploads.
    console.error("Rate limit check failed; failing open.", err);
    return { success: true };
  }
}
