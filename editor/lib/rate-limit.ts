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

export async function checkRateLimit(request: Request): Promise<{ success: boolean }> {
  if (!ratelimit) {
    // Not configured (e.g. local dev without Upstash credentials) — don't
    // block local development on a production-only dependency.
    return { success: true };
  }
  const ip =
    request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ??
    request.headers.get("x-real-ip") ??
    "unknown";
  const { success } = await ratelimit.limit(ip);
  return { success };
}
