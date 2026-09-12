import "server-only";

export class PipelineServiceError extends Error {
  status: number;
  constructor(message: string, status: number) {
    super(message);
    this.status = status;
  }
}

function requireConfig(): { url: string; secret: string } {
  const url = process.env.PIPELINE_SERVICE_URL;
  const secret = process.env.PIPELINE_SHARED_SECRET;
  if (!url || !secret) {
    throw new PipelineServiceError("處理服務尚未設定完成，請聯絡管理員。", 500);
  }
  return { url, secret };
}

async function callService(path: string, init: RequestInit): Promise<Response> {
  const { url, secret } = requireConfig();
  try {
    return await fetch(`${url}${path}`, {
      ...init,
      headers: { ...init.headers, "x-pipeline-secret": secret },
    });
  } catch {
    // Usually a dropped connection mid-upload rather than the service
    // actually being down — re-uploading (a fresh stream from the start)
    // is the real fix, not just waiting.
    throw new PipelineServiceError("與處理服務的連線中斷了，請重新上傳一次影片。", 502);
  }
}

export async function getPipelineJob(jobId: string): Promise<unknown | null> {
  const response = await callService(`/jobs/${jobId}`, { method: "GET" });
  if (response.status === 404) return null;
  if (!response.ok) throw new PipelineServiceError("無法連接到處理服務。", 502);
  return response.json();
}

export async function cancelPipelineJob(jobId: string): Promise<boolean> {
  const response = await callService(`/jobs/${jobId}`, { method: "DELETE" });
  if (!response.ok) return false;
  const data = await response.json().catch(() => ({ cancelled: false }));
  return Boolean(data.cancelled);
}

export async function fetchPipelineAudio(jobId: string, rangeHeader: string | null): Promise<Response> {
  return callService(`/jobs/${jobId}/audio`, {
    method: "GET",
    headers: rangeHeader ? { range: rangeHeader } : {},
  });
}
