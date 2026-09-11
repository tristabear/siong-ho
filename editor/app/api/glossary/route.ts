import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

const MAX_ENTRIES_PER_USER = 300;

export async function GET() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "Unauthorized" }, { status: 401 });

  const { data, error } = await supabase
    .from("glossary_entries")
    .select("id, source, target")
    .eq("user_id", user.id)
    .order("source", { ascending: true });

  if (error) return Response.json({ error: error.message }, { status: 500 });
  return Response.json(data);
}

export async function POST(request: Request) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "Unauthorized" }, { status: 401 });

  const body = await request.json();
  const source = typeof body.source === "string" ? body.source.trim() : "";
  const target = typeof body.target === "string" ? body.target.trim() : "";
  if (!source || !target) {
    return Response.json({ error: "請輸入原字詞與正確字詞。" }, { status: 400 });
  }

  const { count, error: countError } = await supabase
    .from("glossary_entries")
    .select("id", { count: "exact", head: true })
    .eq("user_id", user.id);
  if (countError) return Response.json({ error: countError.message }, { status: 500 });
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
    return Response.json({ error: error.message }, { status: 500 });
  }
  return Response.json(data, { status: 201 });
}
