import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

// Sized against the ~16KB request-header budget the glossary travels in, not
// against anything about the database: every entry is shipped to the pipeline
// service as one JSON header value (x-user-glossary in lib/server/pipeline-client.ts),
// and uvicorn/h11 caps the WHOLE request head — this header plus x-openai-key,
// x-pipeline-secret, content-length and the rest — at 16KB by default.
// ASCII-escaping inflates CJK roughly 6x (one character becomes "\uXXXX"), so
// don't raise this without redoing that math; overshooting turns every upload
// into a 431 or a dropped connection rather than a clean error.
const MAX_ENTRIES_PER_USER = 100;

export async function GET() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "請先登入。" }, { status: 401 });

  const { data, error } = await supabase
    .from("glossary_entries")
    .select("id, source, target")
    .eq("user_id", user.id)
    .order("source", { ascending: true });

  if (error) {
    console.error("Failed to list glossary entries:", error.message);
    return Response.json({ error: "載入詞彙失敗，請稍後再試。" }, { status: 500 });
  }
  return Response.json(data);
}

export async function POST(request: Request) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "請先登入。" }, { status: 401 });

  const body = await request.json();
  const rawSource = typeof body.source === "string" ? body.source.trim() : "";
  const target = typeof body.target === "string" ? body.target.trim() : "";
  if (!target) {
    return Response.json({ error: "請輸入正確字詞。" }, { status: 400 });
  }
  // No known mis-typed form yet — store it as a self-mapping ("find X,
  // replace with X") so it still biases the transcription prompt via
  // build_initial_prompt()'s glossary.values(), while apply_glossary()'s
  // find-replace pass over it is a harmless no-op. Also keeps every
  // consumer (the DB's NOT NULL + UNIQUE(user_id, source) columns, the
  // pipeline's Record<string,string> glossary shape) unchanged.
  const source = rawSource || target;

  const { count, error: countError } = await supabase
    .from("glossary_entries")
    .select("id", { count: "exact", head: true })
    .eq("user_id", user.id);
  if (countError) {
    console.error("Failed to count glossary entries:", countError.message);
    return Response.json({ error: "新增失敗，請稍後再試。" }, { status: 500 });
  }
  if ((count ?? 0) >= MAX_ENTRIES_PER_USER) {
    return Response.json(
      { error: `最多只能新增 ${MAX_ENTRIES_PER_USER} 筆詞彙。` },
      { status: 400 }
    );
  }

  const { data, error } = await supabase
    .from("glossary_entries")
    .insert({ user_id: user.id, source, target })
    .select("id, source, target")
    .single();

  if (error) {
    if (error.code === "23505") {
      return Response.json({ error: "這個字詞已經存在。" }, { status: 409 });
    }
    console.error("Failed to insert glossary entry:", error.message);
    return Response.json({ error: "新增失敗，請稍後再試。" }, { status: 500 });
  }
  return Response.json(data, { status: 201 });
}
