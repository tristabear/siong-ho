import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export async function DELETE(_request: Request, { params }: { params: Promise<{ id: string }> }) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "請先登入。" }, { status: 401 });

  const { id } = await params;
  const { error } = await supabase
    .from("glossary_entries")
    .delete()
    .eq("id", id)
    .eq("user_id", user.id);

  if (error) {
    console.error("Failed to delete glossary entry:", error.message);
    return Response.json({ error: "刪除失敗，請稍後再試。" }, { status: 500 });
  }
  return new Response(null, { status: 204 });
}
