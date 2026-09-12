"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { getStoredApiKey } from "@/components/ApiKeyGate";

/**
 * Video upload and pipeline progress. Everything here happens in front of
 * the editor: once the pipeline finishes, the resulting elements are handed
 * to the page and the normal editing view takes over.
 */

type Props = {
  maxCharsPerLine: number;
  linesPerElement: number;
  onElements: (elements: unknown, fileName: string, audioUrl: string | null) => void;
};

type Phase = "idle" | "uploading" | "processing" | "error";

const STEPS = [
  { key: "upload", label: "上傳影片" },
  { key: "audio", label: "擷取音訊" },
  { key: "transcribe", label: "語音轉文字" },
  { key: "align", label: "對齊逐字時間軸" },
  { key: "glossary", label: "套用詞彙修正" },
  { key: "chunk", label: "切分字幕段落" },
] as const;

const POLL_MS = 1000;
// A dropped connection between the editor and the processing service mid
// upload (observed in production as an intermittent Fly.io inter-app relay
// failure on large files) is transient, not a real failure — the fix is to
// resend the file, which the browser can still do since it holds the
// original File object. Retry automatically before bothering the user.
const MAX_UPLOAD_RETRIES = 2;
const RETRY_DELAY_MS = 2000;

function formatElapsed(ms: number): string {
  const total = Math.floor(ms / 1000);
  const m = Math.floor(total / 60);
  const s = total % 60;
  return m > 0 ? `${m} 分 ${String(s).padStart(2, "0")} 秒` : `${s} 秒`;
}

export default function UploadPanel({ maxCharsPerLine, linesPerElement, onElements }: Props) {
  const [phase, setPhase] = useState<Phase>("idle");
  const [stage, setStage] = useState<string>("upload");
  const [uploadPercent, setUploadPercent] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [detail, setDetail] = useState<string | null>(null);
  const [startedAt, setStartedAt] = useState<number | null>(null);
  const [elapsed, setElapsed] = useState(0);
  const [dragOver, setDragOver] = useState(false);
  const [retryNotice, setRetryNotice] = useState<string | null>(null);

  const fileInput = useRef<HTMLInputElement | null>(null);
  const jobId = useRef<string | null>(null);
  const xhr = useRef<XMLHttpRequest | null>(null);
  const cancelled = useRef(false);

  // A ticking elapsed time is the honest signal that a long stage is alive.
  useEffect(() => {
    if (startedAt === null) return;
    const timer = setInterval(() => setElapsed(Date.now() - startedAt), 1000);
    return () => clearInterval(timer);
  }, [startedAt]);

  const fail = useCallback((message: string, extra?: string | null) => {
    setPhase("error");
    setError(message);
    setDetail(extra ?? null);
    setStartedAt(null);
  }, []);

  const poll = useCallback(
    async (id: string) => {
      while (!cancelled.current) {
        await new Promise((r) => setTimeout(r, POLL_MS));
        if (cancelled.current) return;

        let res: Response;
        try {
          res = await fetch(`/api/pipeline/${id}`, { cache: "no-store" });
        } catch {
          continue; // a dropped poll is not a failed job; try again
        }

        if (res.status === 404) {
          fail("這個工作已經不存在了。如果伺服器重新啟動過，請重新上傳。");
          return;
        }
        if (!res.ok) continue;

        const job = await res.json();
        setStage(job.stage);

        if (job.stage === "done") {
          if (!Array.isArray(job.elements) || job.elements.length === 0) {
            fail("處理完成，但沒有產生任何字幕。");
            return;
          }
          onElements(
            job.elements,
            job.fileName || "captions",
            job.hasAudio ? `/api/pipeline/${id}/audio` : null
          );
          return;
        }
        if (job.stage === "error") {
          fail(job.error || "處理失敗。", job.detail);
          return;
        }
        if (job.stage === "cancelled") {
          setPhase("idle");
          setStartedAt(null);
          return;
        }
      }
    },
    [fail, onElements]
  );

  const upload = useCallback(
    async (file: File, attempt = 0) => {
      cancelled.current = false;
      setPhase("uploading");
      setStage("upload");
      setUploadPercent(0);
      setError(null);
      setDetail(null);
      setRetryNotice(null);
      if (attempt === 0) {
        setStartedAt(Date.now());
        setElapsed(0);
      }

      // The video is sent straight from the browser to the pipeline
      // service, not relayed through this Next.js server — relaying large
      // uploads through it was the actual cause of repeated production
      // failures (Fly.io's inter-app "backhaul" relay dropping the stream).
      // This one small same-origin call gets a short-lived signed token
      // (after Next.js's own rate-limit + personal-glossary lookup), since
      // the browser can never hold the long-lived pipeline secret.
      let auth: { token: string; pipelineUrl: string };
      try {
        const authRes = await fetch("/api/pipeline/authorize", { method: "POST" });
        const authBody = await authRes.json().catch(() => ({}));
        if (!authRes.ok) {
          fail(authBody.error ?? `授權失敗（${authRes.status}）。`);
          return;
        }
        auth = authBody;
      } catch {
        fail("無法連線到伺服器，請檢查網路連線後再試一次。");
        return;
      }
      if (cancelled.current) return;

      const params = new URLSearchParams({
        filename: file.name,
        maxCharsPerLine: String(maxCharsPerLine),
        linesPerElement: String(linesPerElement),
      });

      // XHR rather than fetch: it reports upload progress, which matters
      // when the file is hundreds of megabytes.
      const request = new XMLHttpRequest();
      xhr.current = request;
      request.open("POST", `${auth.pipelineUrl}/jobs?${params}`);
      request.setRequestHeader("Content-Type", file.type || "application/octet-stream");
      request.setRequestHeader("x-upload-token", auth.token);
      const apiKey = getStoredApiKey();
      if (apiKey) request.setRequestHeader("x-openai-key", apiKey);

      request.upload.onprogress = (e) => {
        if (e.lengthComputable) setUploadPercent(Math.round((e.loaded / e.total) * 100));
      };

      // A dropped connection to the pipeline (an XHR-level network error,
      // or a 5xx from the service itself) is worth retrying with a fresh
      // upload; anything else (bad key, expired token, rate limit, file
      // too large) is a real failure retrying can't fix.
      function retryOrFail(message: string, extra?: string | null) {
        if (attempt < MAX_UPLOAD_RETRIES && !cancelled.current) {
          setRetryNotice(`連線中斷，正在重新上傳…（第 ${attempt + 1} 次重試）`);
          setTimeout(() => {
            if (!cancelled.current) upload(file, attempt + 1);
          }, RETRY_DELAY_MS);
          return;
        }
        fail(message, extra);
      }

      request.onload = () => {
        xhr.current = null;
        let body: { jobId?: string; detail?: string } = {};
        try {
          body = JSON.parse(request.responseText);
        } catch {
          /* fall through to the status check below */
        }
        if (request.status !== 202 || !body.jobId) {
          if (request.status >= 500) {
            retryOrFail(body.detail ?? `上傳失敗（${request.status}）。`);
            return;
          }
          fail(body.detail ?? `上傳失敗（${request.status}）。`);
          return;
        }
        jobId.current = body.jobId;
        setPhase("processing");
        setStage("audio");
        void poll(body.jobId);
      };

      request.onerror = () => {
        xhr.current = null;
        retryOrFail("無法連線到伺服器，請檢查網路連線後再試一次。");
      };

      request.send(file);
    },
    [fail, linesPerElement, maxCharsPerLine, poll]
  );

  const cancel = useCallback(async () => {
    cancelled.current = true;
    xhr.current?.abort();
    xhr.current = null;
    if (jobId.current) {
      try {
        await fetch(`/api/pipeline/${jobId.current}`, { method: "DELETE" });
      } catch {
        /* the job will be cleaned up when the process exits anyway */
      }
      jobId.current = null;
    }
    setPhase("idle");
    setStartedAt(null);
    setRetryNotice(null);
  }, []);

  useEffect(() => () => { cancelled.current = true; }, []);

  const busy = phase === "uploading" || phase === "processing";
  const activeIndex = STEPS.findIndex((s) => s.key === stage);

  return (
    <section className="panel">
      <h2 className="panel-title">上傳影片</h2>

      {!busy && (
        <>
          <p className="panel-lead">
            自動轉成逐字稿、對齊每個字的時間軸、套用詞彙修正並切分成字幕段落，
            完成後直接在這裡開啟編輯。
          </p>

          {phase === "error" && (
            <div className="error" role="alert">
              <strong>{error}</strong>
              {detail && <pre className="error-detail">{detail}</pre>}
            </div>
          )}

          <div
            className="dropzone dropzone-compact"
            data-over={dragOver}
            onDragOver={(e) => {
              e.preventDefault();
              setDragOver(true);
            }}
            onDragLeave={() => setDragOver(false)}
            onDrop={(e) => {
              e.preventDefault();
              setDragOver(false);
              const file = e.dataTransfer.files?.[0];
              if (file) void upload(file);
            }}
          >
            <input
              ref={fileInput}
              type="file"
              accept="video/*,audio/*"
              className="visually-hidden"
              onChange={(e) => {
                const file = e.target.files?.[0];
                if (file) void upload(file);
                e.target.value = "";
              }}
            />
            <button type="button" className="btn btn-primary" onClick={() => fileInput.current?.click()}>
              {phase === "error" ? "換一支影片" : "選擇影片"}
            </button>
            <p className="hint">
              音訊會傳送到 OpenAI 進行語音辨識，其餘處理都在本機完成。
            </p>
          </div>
        </>
      )}

      {busy && (
        <>
          {retryNotice && (
            <div className="notice">
              <strong>{retryNotice}</strong>
            </div>
          )}
          <ol className="steps">
            {STEPS.map((step, i) => {
              const state =
                i < activeIndex ? "done" : i === activeIndex ? "active" : "pending";
              return (
                <li key={step.key} className="step" data-state={state}>
                  <span className="step-mark" aria-hidden="true" />
                  <span className="step-label">{step.label}</span>
                  {step.key === "upload" && phase === "uploading" && (
                    <span className="step-meta">{uploadPercent}%</span>
                  )}
                  {state === "done" && <span className="step-meta">完成</span>}
                </li>
              );
            })}
          </ol>

          <div className="panel-footer">
            <span className="stat">
              已經 {formatElapsed(elapsed)}
              {stage === "align" && "・這一步最久"}
            </span>
            <button type="button" className="btn btn-quiet" onClick={cancel}>
              取消
            </button>
          </div>
        </>
      )}
    </section>
  );
}
