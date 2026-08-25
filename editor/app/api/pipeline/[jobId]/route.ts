import { cancelJob, getJob } from "@/lib/server/jobs";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

type Context = { params: Promise<{ jobId: string }> };

export async function GET(_request: Request, { params }: Context) {
  const { jobId } = await params;
  const job = getJob(jobId);

  if (!job) {
    // Also covers a job lost to a dev-server restart.
    return Response.json({ error: "That job is no longer available." }, { status: 404 });
  }

  return Response.json(job);
}

export async function DELETE(_request: Request, { params }: Context) {
  const { jobId } = await params;
  const cancelled = cancelJob(jobId);
  return Response.json({ cancelled });
}
