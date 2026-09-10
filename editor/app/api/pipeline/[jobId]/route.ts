import { cancelPipelineJob, getPipelineJob, PipelineServiceError } from "@/lib/server/pipeline-client";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type Context = { params: Promise<{ jobId: string }> };

export async function GET(_request: Request, { params }: Context) {
  const { jobId } = await params;
  try {
    const job = await getPipelineJob(jobId);
    if (!job) {
      return Response.json({ error: "That job is no longer available." }, { status: 404 });
    }
    return Response.json(job);
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
}

export async function DELETE(_request: Request, { params }: Context) {
  const { jobId } = await params;
  try {
    const cancelled = await cancelPipelineJob(jobId);
    return Response.json({ cancelled });
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
}
