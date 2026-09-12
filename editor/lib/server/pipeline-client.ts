import "server-only";

import { asciiSafeJSON } from "@/lib/ascii-json";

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

export async function startPipelineJob(
  body: ReadableStream,
  contentLength: number,
  params: { filename: string; maxCharsPerLine: number; linesPerElement: number },
  openaiApiKey: string,
  userGlossary?: Record<string, string>
): Promise<{ jobId: string; stage: string }> {
  const search = new URLSearchParams({
    filename: params.filename,
    maxCharsPerLine: String(params.maxCharsPerLine),
    linesPerElement: String(params.linesPerElement),
  });
  const headers: Record<string, string> = {
    "x-openai-key": openaiApiKey,
    "content-length": String(contentLength),
  };
  if (userGlossary && Object.keys(userGlossary).length > 0) {
    // Must be ASCII-escaped, not plain JSON.stringify: glossary terms are CJK,
    // and `fetch` rejects header values containing anything above U+00FF with a
    // TypeError — which callService's catch-all would then have reported to the
    // user as a bogus "service unavailable" 502 on every single upload.
    // json.loads on the Python side decodes this back to the original
    // characters, so the service needs no matching change.
    headers["x-user-glossary"] = asciiSafeJSON(userGlossary);
  }
  const response = await callService(`/jobs?${search}`, {
    method: "POST",
    // Node's fetch requires `duplex` to send a streamed (non-buffered) body.
    // @ts-expect-error -- not yet in the lib.dom.d.ts RequestInit type
    duplex: "half",
    body,
    headers,
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => ({}));
    throw new PipelineServiceError(detail.detail ?? "無法啟動處理工作。", response.status);
  }
  return response.json();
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
