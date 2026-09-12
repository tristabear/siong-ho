import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export async function GET() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "請先登入。" }, { status: 401 });

  const { data, error } = await supabase
    .from("projects")
    .select("id, name, file_name, max_chars_per_line, updated_at, elements")
    .order("updated_at", { ascending: false });

  if (error) {
    console.error("Failed to list projects:", error.message);
    return Response.json({ error: "載入專案失敗，請稍後再試。" }, { status: 500 });
  }
  return Response.json(data);
}

export async function POST(request: Request) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "請先登入。" }, { status: 401 });

  const body = await request.json();
  const { id, name, file_name, elements, transcript, max_chars_per_line } = body;

  if (!name || !file_name || !Array.isArray(elements)) {
    return Response.json({ error: "缺少必要欄位。" }, { status: 400 });
  }

  const row = {
    user_id: user.id,
    name,
    file_name,
    elements,
    transcript: transcript ?? null,
    max_chars_per_line: max_chars_per_line ?? 6,
  };

  let result;
  if (id) {
    result = await supabase
      .from("projects")
      .update(row)
      .eq("id", id)
      .eq("user_id", user.id)
      .select("id")
      .single();
  } else {
    result = await supabase.from("projects").insert(row).select("id").single();
  }

  if (result.error) {
    console.error("Failed to save project:", result.error.message);
    return Response.json({ error: "儲存專案失敗，請稍後再試。" }, { status: 500 });
  }
  return Response.json({ id: result.data.id }, { status: id ? 200 : 201 });
}

export async function DELETE(request: Request) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "請先登入。" }, { status: 401 });

  const { searchParams } = new URL(request.url);
  const id = searchParams.get("id");
  if (!id) return Response.json({ error: "缺少專案 ID。" }, { status: 400 });

  const { error } = await supabase
    .from("projects")
    .delete()
    .eq("id", id)
    .eq("user_id", user.id);

  if (error) {
    console.error("Failed to delete project:", error.message);
    return Response.json({ error: "刪除專案失敗，請稍後再試。" }, { status: 500 });
  }
  return new Response(null, { status: 204 });
}
