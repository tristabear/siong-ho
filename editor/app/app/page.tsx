"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import BlockCard from "@/components/BlockCard";
import BrandHeader from "@/components/BrandHeader";
import UploadPanel from "@/components/UploadPanel";
import AuthPanel from "@/components/AuthPanel";
import ApiKeyGate from "@/components/ApiKeyGate";
import LoginPromptStep from "@/components/LoginPromptStep";
import { useSupabaseAuth } from "@/lib/supabase/useSupabaseAuth";
import type { CaptionDoc } from "@/lib/document";
import {
  breakBlockAtLine,
  deleteBlock,
  deriveProjectTitle,
  docFromElements,
  editLine,
  explodeNewlines,
  isCaptionDoc,
  isElementJson,
  mergeBlockUp,
  mergeLineBackwards,
  splitLine,
} from "@/lib/document";
import type { Caret } from "@/lib/document";
import { makeBlock, makeLine, retokenize, stringIndexFromTokenIndex } from "@/lib/tokens";
import { buildSrt, buildWordTimings, findIssues, resolveTimings } from "@/lib/timing";

const STORAGE_KEY = "caption-tool/session@1";
const DEFAULT_MAX_CHARS = 6;

// How long after the last edit before we auto-save to Supabase.
const AUTOSAVE_DEBOUNCE_MS = 2000;

type SavedProjectMeta = {
  id: string;
  name: string;
  file_name: string;
  max_chars_per_line: number;
  updated_at: string;
  elements: unknown;
};

function download(filename: string, content: string, mime: string, bom = false) {
  const parts = bom ? ["﻿", content] : [content];
  const blob = new Blob(parts, { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function rehydrate(doc: CaptionDoc): CaptionDoc {
  return doc.map((b) => makeBlock(b.lines.map((l) => makeLine(l.tokens))));
}

export default function Page() {
  const [doc, setDoc] = useState<CaptionDoc | null>(null);
  const [fileName, setFileName] = useState<string>("captions");
  const [maxChars, setMaxChars] = useState(DEFAULT_MAX_CHARS);
  const [error, setError] = useState<string | null>(null);
  const [restored, setRestored] = useState(false);
  const [audioUrl, setAudioUrl] = useState<string | null>(null);
  const [playingBlock, setPlayingBlock] = useState<string | null>(null);

  // Auth + project persistence
  const { user, signInWithPassword, signUpWithPassword, signOut } = useSupabaseAuth();
  const [projectId, setProjectId] = useState<string | null>(null);

  // Shown once per anonymous browser, then remembered.
  const LOGIN_PROMPT_KEY = "caption-tool/login-prompt-dismissed@1";
  const [loginPromptDismissed, setLoginPromptDismissed] = useState<boolean | null>(null);

  useEffect(() => {
    try {
      setLoginPromptDismissed(localStorage.getItem(LOGIN_PROMPT_KEY) === "1");
    } catch {
      setLoginPromptDismissed(true); // private mode / storage unavailable — don't block the tool over this
    }
  }, []);

  function dismissLoginPrompt() {
    try {
      localStorage.setItem(LOGIN_PROMPT_KEY, "1");
    } catch {
      /* quota or private mode — the in-memory state below still works for this session */
    }
    setLoginPromptDismissed(true);
  }

  const [saveStatus, setSaveStatus] = useState<"idle" | "saving" | "saved" | "error">("idle");
  const [projects, setProjects] = useState<SavedProjectMeta[]>([]);
  const [showProjects, setShowProjects] = useState(false);

  const caretRef = useRef<Caret | null>(null);
  const inputs = useRef(new Map<string, HTMLTextAreaElement>());
  const audioRef = useRef<HTMLAudioElement | null>(null);
  const stopAtRef = useRef<number | null>(null);
  const autosaveTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  // Refs so the autosave callback always reads the latest value without being
  // added to the effect's dependency array (which would cause infinite loops).
  const projectIdRef = useRef<string | null>(null);
  const userRef = useRef<typeof user>(undefined);

  const registerRef = useCallback((lineId: string, el: HTMLTextAreaElement | null) => {
    if (el) inputs.current.set(lineId, el);
    else inputs.current.delete(lineId);
  }, []);

  // Resume the last session from localStorage.
  useEffect(() => {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      if (!raw) return;
      const saved = JSON.parse(raw);
      if (Array.isArray(saved.doc) && saved.doc.length) {
        setDoc(rehydrate(saved.doc));
        setFileName(saved.fileName ?? "captions");
        setMaxChars(saved.maxChars ?? DEFAULT_MAX_CHARS);
        if (saved.projectId) setProjectId(saved.projectId);
        setRestored(true);
      }
    } catch {
      /* a corrupt session should never block the editor */
    }
  }, []);

  // Persist to localStorage on every change.
  useEffect(() => {
    if (!doc) return;
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify({ doc, fileName, maxChars, projectId }));
    } catch {
      /* quota or private mode */
    }
  }, [doc, fileName, maxChars, projectId]);

  // Keep refs in sync so autosave always reads the latest values.
  useEffect(() => { projectIdRef.current = projectId; }, [projectId]);
  useEffect(() => { userRef.current = user; }, [user]);

  // Load project list when user logs in.
  useEffect(() => {
    if (!user) { setProjects([]); return; }
    fetch("/api/projects")
      .then((r) => r.json())
      .then((data) => { if (Array.isArray(data)) setProjects(data); })
      .catch(() => {});
  }, [user]);

  // Auto-save to Supabase when doc changes (logged-in users only).
  useEffect(() => {
    if (!doc) return;
    if (autosaveTimer.current) clearTimeout(autosaveTimer.current);
    // Marked "saving" the moment there's something new to persist, not only
    // once the debounced request actually fires — startOver reads this to
    // decide whether it's safe to skip its confirmation, so it has to stay
    // true for the *entire* unsaved window, debounce delay included.
    if (userRef.current) setSaveStatus("saving");
    autosaveTimer.current = setTimeout(() => {
      if (!userRef.current) return;
      const currentProjectId = projectIdRef.current;
      fetch("/api/projects", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          id: currentProjectId ?? undefined,
          name: fileName,
          file_name: fileName,
          elements: doc,
          max_chars_per_line: maxChars,
        }),
      })
        .then((r) => r.json())
        .then((data) => {
          if (data.id && !currentProjectId) {
            projectIdRef.current = data.id;
            setProjectId(data.id);
            setProjects((prev) => [
              {
                id: data.id,
                name: fileName,
                file_name: fileName,
                max_chars_per_line: maxChars,
                updated_at: new Date().toISOString(),
                elements: doc,
              },
              ...prev,
            ]);
          }
          setSaveStatus("saved");
          setTimeout(() => setSaveStatus("idle"), 2000);
        })
        .catch(() => setSaveStatus("error"));
    }, AUTOSAVE_DEBOUNCE_MS);
  }, [doc, fileName, maxChars]);

  // Put the caret where the structural edit says it belongs.
  useEffect(() => {
    const caret = caretRef.current;
    if (!caret || !doc) return;
    caretRef.current = null;
    const el = inputs.current.get(caret.lineId);
    if (!el) return;
    const block = doc.find((b) => b.lines.some((l) => l.id === caret.lineId));
    const line = block?.lines.find((l) => l.id === caret.lineId);
    const pos = line ? stringIndexFromTokenIndex(line.tokens, caret.tokenIndex) : 0;
    el.focus({ preventScroll: true });
    el.setSelectionRange(pos, pos);
  }, [doc]);

  const timings = useMemo(() => (doc ? resolveTimings(doc) : []), [doc]);
  const issues = useMemo(() => (doc ? findIssues(doc, timings) : []), [doc, timings]);

  const overLimitCount = useMemo(() => {
    if (!doc) return 0;
    return doc.reduce(
      (n, b) => n + b.lines.filter((l) => l.tokens.length > maxChars).length,
      0
    );
  }, [doc, maxChars]);

  const untimedCount = issues.filter((i) => i.kind === "derived").length;
  const misalignedBlocks = useMemo(
    () => new Set(issues.filter((i) => i.kind === "maybe-misaligned").map((i) => i.blockIndex)),
    [issues]
  );

  const handlePipelineElements = useCallback(
    (elements: unknown, name: string, audio: string | null) => {
      if (!isElementJson(elements)) {
        setError("字幕處理完成，但編輯器無法讀取結果。");
        return;
      }
      setError(null);
      setDoc(docFromElements(elements));
      setFileName(name);
      setAudioUrl(audio);
      setRestored(false);
      setProjectId(null); // new pipeline run = new project
    },
    []
  );

  async function loadProject(id: string) {
    setShowProjects(false);
    try {
      const res = await fetch(`/api/projects/${id}`);
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        setError(body.error ?? "載入專案失敗，請稍後再試。");
        return;
      }
      const data = await res.json();
      // A saved project's elements are the editor's own document shape
      // (Block[]), written straight from `doc` on autosave — not pipeline
      // ElementJson, which is a different shape entirely.
      if (!isCaptionDoc(data.elements)) {
        setError("載入專案失敗：資料格式錯誤。");
        return;
      }
      setDoc(rehydrate(data.elements));
      setFileName(data.file_name);
      setMaxChars(data.max_chars_per_line ?? DEFAULT_MAX_CHARS);
      setProjectId(data.id);
      setAudioUrl(null);
      setRestored(false);
      setError(null);
    } catch {
      setError("載入專案失敗，請檢查網路連線。");
    }
  }

  async function deleteProject(id: string) {
    await fetch(`/api/projects?id=${id}`, { method: "DELETE" });
    setProjects((prev) => prev.filter((p) => p.id !== id));
    if (projectId === id) {
      setProjectId(null);
    }
  }

  // Renames only the list label — file_name (the original upload's name,
  // used for exports) and the project's actual content are untouched.
  async function renameProject(p: SavedProjectMeta) {
    const nextName = window.prompt("專案名稱", p.name);
    if (nextName === null) return;
    const trimmed = nextName.trim();
    if (!trimmed || trimmed === p.name) return;
    try {
      const res = await fetch("/api/projects", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          id: p.id,
          name: trimmed,
          file_name: p.file_name,
          elements: p.elements,
          max_chars_per_line: p.max_chars_per_line,
        }),
      });
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        setError(body.error ?? "重新命名失敗，請稍後再試。");
        return;
      }
      setProjects((prev) => prev.map((proj) => (proj.id === p.id ? { ...proj, name: trimmed } : proj)));
    } catch {
      setError("重新命名失敗，請檢查網路連線。");
    }
  }

  const playBlock = useCallback(
    (blockId: string, start: number, end: number) => {
      const el = audioRef.current;
      if (!el) return;
      if (playingBlock === blockId && !el.paused) {
        el.pause();
        setPlayingBlock(null);
        return;
      }
      stopAtRef.current = end;
      el.currentTime = start;
      setPlayingBlock(blockId);
      void el.play().catch(() => {
        setPlayingBlock(null);
        stopAtRef.current = null;
      });
    },
    [playingBlock]
  );

  const startOver = useCallback(() => {
    // A logged-in project is genuinely safe to leave without asking only
    // once its autosave has actually landed — saveStatus stays "saving"
    // for the whole debounce-plus-request window (see the autosave
    // effect), not just while the request is in flight, so this can't
    // race a just-typed edit that hasn't reached Supabase yet.
    const alreadySaved = user && saveStatus !== "saving" && saveStatus !== "error";
    if (!alreadySaved && !window.confirm("要放棄目前的字幕，重新上傳影片嗎？")) return;
    try { localStorage.removeItem(STORAGE_KEY); } catch { /* ok */ }
    setDoc(null);
    setError(null);
    setAudioUrl(null);
    setPlayingBlock(null);
    setRestored(false);
    setProjectId(null);
  }, [user, saveStatus]);

  const handleChangeText = useCallback((lineId: string, nextText: string) => {
    setDoc((current) => {
      if (!current) return current;
      const block = current.find((b) => b.lines.some((l) => l.id === lineId));
      const line = block?.lines.find((l) => l.id === lineId);
      if (!line) return current;
      return editLine(current, lineId, retokenize(line.tokens, nextText));
    });
  }, []);

  const handleSplit = useCallback((lineId: string, tokenIndex: number) => {
    setDoc((current) => {
      if (!current) return current;
      const result = splitLine(current, lineId, tokenIndex);
      caretRef.current = result.caret;
      return result.doc;
    });
  }, []);

  const handleMergeBackwards = useCallback((lineId: string) => {
    setDoc((current) => {
      if (!current) return current;
      const result = mergeLineBackwards(current, lineId);
      caretRef.current = result.caret;
      return result.doc;
    });
  }, []);

  const handlePasteMultiline = useCallback((lineId: string, text: string) => {
    setDoc((current) => {
      if (!current) return current;
      const result = explodeNewlines(current, lineId, text);
      caretRef.current = result.caret;
      return result.doc;
    });
  }, []);

  const exportSrt = useCallback(() => {
    if (!doc) return;
    download(`${fileName}.srt`, buildSrt(doc, resolveTimings(doc)), "application/x-subrip;charset=utf-8", true);
  }, [doc, fileName]);

  const exportWordTimings = useCallback(() => {
    if (!doc) return;
    download(
      `${fileName}.words.json`,
      JSON.stringify(buildWordTimings(doc, resolveTimings(doc)), null, 2),
      "application/json"
    );
  }, [doc, fileName]);

  const saveLabel =
    saveStatus === "saving" ? "儲存中…" :
    saveStatus === "saved"  ? "已儲存 ✓" :
    saveStatus === "error"  ? "儲存失敗" : null;

  // Still resolving session/dismissal state — avoid flashing the wrong screen.
  if (user === undefined || loginPromptDismissed === null) return null;

  if (!user && !loginPromptDismissed && !restored) {
    return (
      <LoginPromptStep
        onSkip={dismissLoginPrompt}
        signInWithPassword={signInWithPassword}
        signUpWithPassword={signUpWithPassword}
      />
    );
  }

  return (
    <>
      <div className="topbar">
        <div className="topbar-inner">
          <BrandHeader />
          <div className="topbar-right">
            {doc && (
              <div className="actions">
                {user && saveLabel && (
                  <span className="save-status">{saveLabel}</span>
                )}
                <button type="button" className="btn" onClick={startOver}>
                  換一支影片
                </button>
              </div>
            )}
            {!doc && user && (
              <a href="/glossary" className="btn btn-quiet">
                我的詞彙
              </a>
            )}
            <AuthPanel
              user={user}
              signInWithPassword={signInWithPassword}
              signUpWithPassword={signUpWithPassword}
              signOut={signOut}
            />
          </div>
        </div>
      </div>

      <main className="shell">
        {audioUrl && (
          <audio
            ref={audioRef}
            src={audioUrl}
            preload="auto"
            onTimeUpdate={(e) => {
              const stopAt = stopAtRef.current;
              if (stopAt !== null && e.currentTarget.currentTime >= stopAt) {
                e.currentTarget.pause();
                stopAtRef.current = null;
                setPlayingBlock(null);
              }
            }}
            onEnded={() => setPlayingBlock(null)}
            onError={() => setAudioUrl(null)}
          />
        )}

        {error && <p className="error">{error}</p>}

        {!doc && (
          <>
            <ApiKeyGate>
              <UploadPanel
                maxCharsPerLine={maxChars}
                linesPerElement={2}
                onElements={handlePipelineElements}
              />
            </ApiKeyGate>

            {user && projects.length > 0 && (
              <section className="panel">
                <div className="panel-header">
                  <h2 className="panel-title">過去的專案</h2>
                  <button
                    type="button"
                    className="btn btn-quiet"
                    onClick={() => setShowProjects((v) => !v)}
                  >
                    {showProjects ? "收起" : `顯示 ${projects.length} 個`}
                  </button>
                </div>
                {showProjects && (
                  <ul className="project-list">
                    {projects.map((p) => {
                      const preview = isCaptionDoc(p.elements) ? deriveProjectTitle(p.elements) : "";
                      return (
                        <li key={p.id} className="project-item">
                          <button
                            type="button"
                            className="project-name"
                            onClick={() => loadProject(p.id)}
                          >
                            {p.name}
                            {preview && <span className="project-preview">{preview}</span>}
                            <span className="project-date">
                              {new Date(p.updated_at).toLocaleDateString("zh-TW")}
                            </span>
                          </button>
                          <button
                            type="button"
                            className="btn btn-quiet btn-sm"
                            onClick={() => renameProject(p)}
                          >
                            重新命名
                          </button>
                          <button
                            type="button"
                            className="btn btn-quiet btn-danger btn-sm"
                            onClick={() => {
                              if (window.confirm(`刪除「${p.name}」？`)) deleteProject(p.id);
                            }}
                          >
                            刪除
                          </button>
                        </li>
                      );
                    })}
                  </ul>
                )}
              </section>
            )}
          </>
        )}

        {doc && (
          <>
            <div className="settings">
              <label className="field">
                每行最多字數
                <input
                  type="number"
                  min={1}
                  max={40}
                  value={maxChars}
                  onChange={(e) => setMaxChars(Math.max(1, Number(e.target.value) || 1))}
                />
              </label>
              <span className="stat">
                {doc.length} 段字幕
                {overLimitCount > 0 && ` · ${overLimitCount} 行超過`}
              </span>
            </div>

            {restored && (
              <p className="notice">
                已載入這台裝置上次編輯的內容。按<strong>換一支影片</strong>可重新開始。
              </p>
            )}

            {untimedCount > 0 && (
              <p className="notice">
                有 <strong>{untimedCount}</strong>{" "}
                段字幕在編輯後已沒有原始時間軸，匯出時會沿用前後字幕的時間，並在下方標示為
                <em> 推估 </em>。
              </p>
            )}

            {misalignedBlocks.size > 0 && (
              <p className="notice">
                有 <strong>{misalignedBlocks.size}</strong>{" "}
                段字幕在自動對齊時可能被壓縮到不合理的時間內，建議對照影片確認。
              </p>
            )}

            {doc.map((block, index) => (
              <BlockCard
                key={block.id}
                block={block}
                index={index}
                timing={timings[index]}
                maybeMisaligned={misalignedBlocks.has(index)}
                maxChars={maxChars}
                canMergeUp={index > 0}
                onPlay={audioUrl ? playBlock : undefined}
                isPlaying={playingBlock === block.id}
                registerRef={registerRef}
                onChangeText={handleChangeText}
                onSplit={handleSplit}
                onMergeBackwards={handleMergeBackwards}
                onPasteMultiline={handlePasteMultiline}
                onBreakAtLine={(b, l) => setDoc((c) => (c ? breakBlockAtLine(c, b, l) : c))}
                onMergeUp={(b) => setDoc((c) => (c ? mergeBlockUp(c, b) : c))}
                onDelete={(b) => setDoc((c) => (c ? deleteBlock(c, b) : c))}
              />
            ))}

            <p className="hint">
              按 <strong>Enter</strong> 在同一段中換行，行與行之間會出現
              <strong>分成兩段</strong>可把它拆成兩段字幕。在一行開頭按{" "}
              <strong>Backspace</strong> 會併回上一行。
              這些都沿用原本的時間軸，不會重新計算。
            </p>

            <div className="footer-actions">
              <button type="button" className="btn" onClick={exportWordTimings}>
                逐字時間軸
              </button>
              <button type="button" className="btn btn-primary" onClick={exportSrt}>
                匯出 SRT
              </button>
            </div>
          </>
        )}
      </main>
    </>
  );
}
