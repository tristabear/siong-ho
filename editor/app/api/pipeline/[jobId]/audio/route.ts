import { fetchPipelineAudio } from "@/lib/server/pipeline-client";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type Context = { params: Promise<{ jobId: string }> };

export async function GET(request: Request, { params }: Context) {
  const { jobId } = await params;
  const range = request.headers.get("range");
  const upstream = await fetchPipelineAudio(jobId, range);

  if (upstream.status === 404) {
    return Response.json({ error: "沒有可播放的音訊。" }, { status: 404 });
  }
  if (!upstream.ok && upstream.status !== 206) {
    return Response.json({ error: "Processing service unavailable." }, { status: 502 });
  }

  return new Response(upstream.body, { status: upstream.status, headers: upstream.headers });
}
