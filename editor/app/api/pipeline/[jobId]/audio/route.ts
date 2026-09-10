import { fetchPipelineAudio, PipelineServiceError } from "@/lib/server/pipeline-client";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type Context = { params: Promise<{ jobId: string }> };

export async function GET(request: Request, { params }: Context) {
  const { jobId } = await params;
  const range = request.headers.get("range");
  try {
    const upstream = await fetchPipelineAudio(jobId, range);

    if (upstream.status === 404) {
      return Response.json({ error: "沒有可播放的音訊。" }, { status: 404 });
    }
    if (upstream.status === 416) {
      return new Response(upstream.body, { status: 416, headers: upstream.headers });
    }
    if (!upstream.ok && upstream.status !== 206) {
      return Response.json({ error: "Processing service unavailable." }, { status: 502 });
    }

    return new Response(upstream.body, { status: upstream.status, headers: upstream.headers });
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
}
