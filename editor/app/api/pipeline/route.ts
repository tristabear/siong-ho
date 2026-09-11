import { PipelineServiceError, startPipelineJob } from "@/lib/server/pipeline-client";
import { checkRateLimit } from "@/lib/rate-limit";
import { createClient } from "@/lib/supabase/server";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const MAX_UPLOAD_BYTES = 500 * 1024 * 1024;

function clampInt(value: string | null, fallback: number, min: number, max: number): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(max, Math.max(min, Math.round(parsed)));
}

export async function POST(request: Request) {
  if (!request.body) {
    return Response.json({ error: "No file was uploaded." }, { status: 400 });
  }

  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (!contentLength || contentLength > MAX_UPLOAD_BYTES) {
    return Response.json({ error: "File is missing or too large (max 500MB)." }, { status: 413 });
  }

  const rateLimit = await checkRateLimit(request);
  if (!rateLimit.success) {
    const headers: HeadersInit | undefined =
      rateLimit.retryAfterSeconds !== undefined
        ? { "Retry-After": String(rateLimit.retryAfterSeconds) }
        : undefined;
    return Response.json(
      { error: "Too many uploads from this address. Try again later." },
      { status: 429, headers }
    );
  }

  const openaiApiKey = request.headers.get("x-openai-key");
  if (!openaiApiKey) {
    return Response.json({ error: "Missing OpenAI API key." }, { status: 400 });
  }

  const url = new URL(request.url);
  const rawName = url.searchParams.get("filename") ?? "video";
  const filename = rawName.slice(0, 200) || "video";
  const maxCharsPerLine = clampInt(url.searchParams.get("maxCharsPerLine"), 6, 1, 40);
  const linesPerElement = clampInt(url.searchParams.get("linesPerElement"), 2, 1, 6);

  // Supabase is consulted only to look up a logged-in user's personal glossary,
  // which is strictly an enhancement: uploading without logging in has to keep
  // working (DECISIONS.md #7). createClient() asserts NEXT_PUBLIC_SUPABASE_* are
  // set and @supabase/ssr throws outright if they aren't, so a misconfiguration
  // here would otherwise take down the anonymous upload path too. Every failure
  // in this block therefore degrades to "no personal glossary" and is logged,
  // never propagated.
  let userGlossary: Record<string, string> | undefined;
  try {
    const supabase = await createClient();
    const {
      data: { user },
    } = await supabase.auth.getUser();

    if (user) {
      const { data, error } = await supabase
        .from("glossary_entries")
        .select("source, target")
        // Redundant with RLS, which already scopes this to the caller — kept
        // for consistency with app/api/glossary/route.ts's queries.
        .eq("user_id", user.id);

      if (error) {
        console.error("Glossary lookup failed; continuing without it:", error.message);
      } else if (data && data.length > 0) {
        userGlossary = Object.fromEntries(data.map((row) => [row.source, row.target]));
      }
    }
  } catch (err) {
    console.error("Could not reach Supabase; continuing without a glossary:", err);
  }

  try {
    const job = await startPipelineJob(
      request.body,
      contentLength,
      { filename, maxCharsPerLine, linesPerElement },
      openaiApiKey,
      userGlossary
    );
    return Response.json(job, { status: 202 });
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
}
