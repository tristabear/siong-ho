import { checkRateLimit } from "@/lib/rate-limit";
import { createClient } from "@/lib/supabase/server";
import { signUploadToken } from "@/lib/server/upload-token";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function POST(request: Request) {
  const rateLimit = await checkRateLimit(request);
  if (!rateLimit.success) {
    const headers: HeadersInit | undefined =
      rateLimit.retryAfterSeconds !== undefined
        ? { "Retry-After": String(rateLimit.retryAfterSeconds) }
        : undefined;
    return Response.json(
      { error: "這個網路位置上傳次數過多，請稍後再試。" },
      { status: 429, headers }
    );
  }

  // Supabase is consulted only to look up a logged-in user's personal glossary,
  // which is strictly an enhancement: uploading without logging in has to keep
  // working (DECISIONS.md #7). Every failure in this block degrades to "no
  // personal glossary" and is logged, never propagated — see the identical
  // reasoning this block used to carry in the old app/api/pipeline/route.ts.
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

  const secret = process.env.PIPELINE_SHARED_SECRET;
  const pipelineUrl = process.env.PIPELINE_SERVICE_URL;
  if (!secret || !pipelineUrl) {
    return Response.json({ error: "處理服務尚未設定完成，請聯絡管理員。" }, { status: 500 });
  }

  const token = signUploadToken({ glossary: userGlossary ?? null }, secret);
  return Response.json({ token, pipelineUrl });
}
