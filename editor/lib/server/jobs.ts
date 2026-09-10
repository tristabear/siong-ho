import "server-only";

import { spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import { existsSync } from "node:fs";
import { rm } from "node:fs/promises";
import path from "node:path";

/**
 * A single pipeline run, tracked in memory.
 *
 * In memory is the right scope here: this is a local-first tool with one
 * user and one machine (DECISIONS.md #5), so there is no database and no
 * queue. The trade-off is that restarting the dev server forgets any job
 * in flight - the editor treats a missing job as a failed one.
 */

export const STAGES = [
  "queued",
  "audio",
  "transcribe",
  "align",
  "glossary",
  "chunk",
  "done",
] as const;

export type Stage = (typeof STAGES)[number] | "error" | "cancelled";

export type Job = {
  id: string;
  stage: Stage;
  message: string;
  fileName: string;
  startedAt: number;
  updatedAt: number;
  /** Populated only once the run finishes successfully. */
  elements?: unknown;
  error?: string;
  detail?: string;
  /** True once the extracted audio is available to play back. */
  hasAudio?: boolean;
  meta: Record<string, unknown>;
};

type JobRecord = Job & {
  child?: ChildProcessWithoutNullStreams;
  workDir: string;
  /** Absolute path, deliberately not part of Job - never sent to the client. */
  audioPath?: string;
};

// Survive dev-server hot reloads, which would otherwise re-evaluate this
// module and drop a job that is still running.
const globalStore = globalThis as unknown as { __captionJobs?: Map<string, JobRecord> };
const jobs: Map<string, JobRecord> = (globalStore.__captionJobs ??= new Map());

export function projectRoot(): string {
  // `next dev`/`next start` run with the cwd set to the editor directory;
  // the Python pipeline and its venv live one level up.
  return process.env.CAPTION_TOOL_ROOT ?? path.resolve(process.cwd(), "..");
}

export function pythonPath(): string {
  return process.env.CAPTION_TOOL_PYTHON ?? path.join(projectRoot(), "venv", "bin", "python");
}

/** Checked before a job starts so setup problems surface immediately. */
export function checkEnvironment(): string | null {
  const python = pythonPath();
  // The paths below are resolved at runtime from the project root, which
  // the bundler cannot analyse. This is a local-only tool that is never
  // deployed (DECISIONS.md #5), so opt out of dependency tracing.
  if (!existsSync(/*turbopackIgnore: true*/ python)) {
    return `Python environment not found at ${python}. Create it with the steps in the project README, or set CAPTION_TOOL_PYTHON.`;
  }
  const script = path.join(projectRoot(), "pipeline.py");
  if (!existsSync(/*turbopackIgnore: true*/ script)) {
    return `pipeline.py not found at ${script}. Set CAPTION_TOOL_ROOT to the project root.`;
  }
  return null;
}

export function getJob(id: string): Job | undefined {
  const record = jobs.get(id);
  if (!record) return undefined;
  const { child, workDir, audioPath, ...job } = record;
  void child;
  void workDir;
  return { ...job, hasAudio: Boolean(audioPath) };
}

/** Server-side only: where this job's audio lives, if it still does. */
export function getJobAudioPath(id: string): string | null {
  const record = jobs.get(id);
  if (!record?.audioPath) return null;
  return existsSync(/*turbopackIgnore: true*/ record.audioPath) ? record.audioPath : null;
}

/** Finished jobs hold on to their audio, so drop the older ones when a new
 *  run starts rather than letting temp directories pile up. */
async function pruneOldJobs(keepId: string) {
  const finished = [...jobs.values()]
    .filter((j) => j.id !== keepId && !j.child)
    .sort((a, b) => b.updatedAt - a.updatedAt);
  for (const record of finished.slice(MAX_KEPT_JOBS)) {
    await cleanup(record);
    jobs.delete(record.id);
  }
}

export type StartOptions = {
  id: string;
  videoPath: string;
  workDir: string;
  fileName: string;
  maxCharsPerLine: number;
  linesPerElement: number;
  openaiApiKey?: string;
};

/** How many finished jobs keep their audio around. */
const MAX_KEPT_JOBS = 2;

export function startJob(options: StartOptions): Job {
  const elementsPath = path.join(options.workDir, "elements.json");

  const record: JobRecord = {
    id: options.id,
    stage: "queued",
    message: "Starting",
    fileName: options.fileName,
    startedAt: Date.now(),
    updatedAt: Date.now(),
    meta: {},
    workDir: options.workDir,
  };
  jobs.set(options.id, record);
  void pruneOldJobs(options.id);

  const child = spawn(
    /*turbopackIgnore: true*/ pythonPath(),
    [
      "-u", // unbuffered, so progress records arrive as they happen
      path.join(projectRoot(), "pipeline.py"),
      options.videoPath,
      "--out",
      elementsPath,
      "--max-chars-per-line",
      String(options.maxCharsPerLine),
      "--lines-per-element",
      String(options.linesPerElement),
      // Kept so the editor can play a caption back while you check it.
      "--keep-audio",
    ],
    {
      cwd: projectRoot(),
      env: options.openaiApiKey
        ? { ...process.env, OPENAI_API_KEY: options.openaiApiKey }
        : process.env,
    }
  );
  record.child = child;

  let stdout = "";
  let stderr = "";

  child.stdout.setEncoding("utf8");
  child.stdout.on("data", (chunk: string) => {
    stdout += chunk;
    const lines = stdout.split("\n");
    stdout = lines.pop() ?? "";
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith("{")) continue; // ignore anything not a record
      try {
        const { stage, message, ...meta } = JSON.parse(trimmed);
        record.meta = { ...record.meta, ...meta };
        record.updatedAt = Date.now();
        if (stage === "done") {
          // The script says "done" before it exits, but the results are
          // not readable until the process closes. Only the close handler
          // may mark the job done, or a poll could land in between and see
          // a finished job with no captions in it.
          record.message = "Finishing";
          continue;
        }
        record.stage = stage;
        record.message = message;
        if (stage === "error") record.error = message;
      } catch {
        /* a partial or unexpected line is not worth failing the job over */
      }
    }
  });

  child.stderr.setEncoding("utf8");
  child.stderr.on("data", (chunk: string) => {
    // Keep only the tail: model downloads and progress bars are noisy, and
    // the useful part of a traceback is at the end.
    stderr = (stderr + chunk).slice(-4000);
  });

  child.on("error", (err) => {
    record.stage = "error";
    record.error = `Could not start the pipeline: ${err.message}`;
    record.updatedAt = Date.now();
  });

  child.on("close", async (code) => {
    record.child = undefined;
    if (record.stage === "cancelled") {
      await cleanup(record);
      return;
    }

    if (code === 0) {
      try {
        const { readFile } = await import("node:fs/promises");
        record.elements = JSON.parse(await readFile(elementsPath, "utf8"));
        record.stage = "done";
        record.message = "Finished";
      } catch (err) {
        record.stage = "error";
        record.error = "The pipeline finished but its output could not be read.";
        record.detail = String(err);
      }
    } else if (record.stage !== "error") {
      record.stage = "error";
      record.error = `The pipeline exited with code ${code}.`;
    }

    if (record.stage === "error") record.detail = stderr.trim() || record.detail;
    record.updatedAt = Date.now();

    if (record.stage === "done") {
      // Drop the uploaded video straight away - it is the big file and
      // nothing needs it again - but keep the small extracted audio so the
      // editor can play captions back.
      await rm(options.videoPath, { force: true }).catch(() => {});
      const audio = path.join(options.workDir, "elements_audio.mp3");
      if (existsSync(/*turbopackIgnore: true*/ audio)) record.audioPath = audio;
    } else {
      await cleanup(record);
    }
  });

  return getJob(options.id)!;
}

export function cancelJob(id: string): boolean {
  const record = jobs.get(id);
  if (!record?.child) return false;
  record.stage = "cancelled";
  record.message = "Cancelled";
  record.updatedAt = Date.now();
  record.child.kill("SIGTERM");
  return true;
}

async function cleanup(record: JobRecord) {
  try {
    await rm(record.workDir, { recursive: true, force: true });
  } catch {
    /* a leftover temp directory is not worth surfacing */
  }
}
