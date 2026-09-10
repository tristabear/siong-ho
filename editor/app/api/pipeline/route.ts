import { createWriteStream } from "node:fs";
import { mkdtemp } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { Readable } from "node:stream";
import { pipeline as streamPipeline } from "node:stream/promises";
import { randomUUID } from "node:crypto";

import { checkEnvironment, startJob } from "@/lib/server/jobs";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const ALLOWED_EXTENSIONS = new Set([
  ".mov", ".mp4", ".m4v", ".avi", ".mkv", ".webm", ".mpg", ".mpeg",
  ".mp3", ".m4a", ".wav", ".aac", ".flac", ".ogg",
]);

function safeExtension(name: string): string {
  const ext = path.extname(name).toLowerCase();
  return ALLOWED_EXTENSIONS.has(ext) ? ext : ".mp4";
}

function clampInt(value: string | null, fallback: number, min: number, max: number): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(max, Math.max(min, Math.round(parsed)));
}

/**
 * Accepts the video as a raw request body rather than multipart form data,
 * so it can be streamed straight to disk. A video is easily hundreds of
 * megabytes and buffering one in memory to parse a form would be wasteful
 * and slow.
 */
export async function POST(request: Request) {
  const problem = checkEnvironment();
  if (problem) {
    return Response.json({ error: problem }, { status: 500 });
  }

  if (!request.body) {
    return Response.json({ error: "No file was uploaded." }, { status: 400 });
  }

  const url = new URL(request.url);
  // Only the extension is taken from the client's filename; the path
  // itself is always one we generate.
  const rawName = url.searchParams.get("filename") ?? "video";
  const displayName = path.basename(rawName).slice(0, 200) || "video";
  const maxCharsPerLine = clampInt(url.searchParams.get("maxCharsPerLine"), 6, 1, 40);
  const linesPerElement = clampInt(url.searchParams.get("linesPerElement"), 2, 1, 6);

  const workDir = await mkdtemp(path.join(os.tmpdir(), "caption-tool-"));
  const videoPath = path.join(workDir, `input${safeExtension(displayName)}`);

  try {
    await streamPipeline(
      Readable.fromWeb(request.body as Parameters<typeof Readable.fromWeb>[0]),
      createWriteStream(videoPath)
    );
  } catch (err) {
    return Response.json(
      { error: "The upload did not complete.", detail: String(err) },
      { status: 400 }
    );
  }

  const openaiApiKey = request.headers.get("x-openai-key") ?? undefined;

  const id = randomUUID();
  const job = startJob({
    id,
    videoPath,
    workDir,
    fileName: displayName.replace(/\.[^.]+$/, "") || "captions",
    maxCharsPerLine,
    linesPerElement,
    openaiApiKey,
  });

  return Response.json({ jobId: job.id, stage: job.stage }, { status: 202 });
}
