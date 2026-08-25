"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import BlockCard from "@/components/BlockCard";
import UploadPanel from "@/components/UploadPanel";
import type { CaptionDoc } from "@/lib/document";
import {
  breakBlockAtLine,
  deleteBlock,
  docFromElements,
  editLine,
  explodeNewlines,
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

function download(filename: string, content: string, mime: string, bom = false) {
  // Subtitle tools that do not assume UTF-8 will guess an encoding, and for
  // Chinese text a wrong guess (Big5, GBK) means mojibake or a refused
  // import. A byte-order mark removes the guess.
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

/** Rebuild ids on restore so a resumed session can never collide with
 *  ids minted later in this one. */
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

  const caretRef = useRef<Caret | null>(null);
  const inputs = useRef(new Map<string, HTMLTextAreaElement>());
  const audioRef = useRef<HTMLAudioElement | null>(null);
  const stopAtRef = useRef<number | null>(null);

  const registerRef = useCallback((lineId: string, el: HTMLTextAreaElement | null) => {
    if (el) inputs.current.set(lineId, el);
    else inputs.current.delete(lineId);
  }, []);

  // Resume the last session. Local only - nothing leaves the device.
  useEffect(() => {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      if (!raw) return;
      const saved = JSON.parse(raw);
      if (Array.isArray(saved.doc) && saved.doc.length) {
        setDoc(rehydrate(saved.doc));
        setFileName(saved.fileName ?? "captions");
        setMaxChars(saved.maxChars ?? DEFAULT_MAX_CHARS);
        setRestored(true);
      }
    } catch {
      /* a corrupt session should never block the editor */
    }
  }, []);

  useEffect(() => {
    if (!doc) return;
    try {
      localStorage.setItem(
        STORAGE_KEY,
        JSON.stringify({ doc, fileName, maxChars })
      );
    } catch {
      /* quota or private mode - editing still works, just no resume */
    }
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

  /** Handoff from the video pipeline into the editor below. */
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
    },
    []
  );

  /** Play just this caption's span, then stop. The audio lives on the
   *  server for the current run only, so it is offered when present and
   *  simply absent after a restored session. */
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
    if (!window.confirm("要放棄目前的字幕，重新上傳影片嗎？")) return;
    try {
      localStorage.removeItem(STORAGE_KEY);
    } catch {
      /* nothing to clean up */
    }
    setDoc(null);
    setError(null);
    setAudioUrl(null);
    setPlayingBlock(null);
    setRestored(false);
  }, []);

  const handleChangeText = useCallback((lineId: string, nextText: string) => {
    setDoc((current) => {
      if (!current) return current;
      const block = current.find((b) => b.lines.some((l) => l.id === lineId));
      const line = block?.lines.find((l) => l.id === lineId);
      if (!line) return current;
      return editLine(current, lineId, retokenize(line.tokens, nextText));
    });
  }, []);

  const handleSplit = useCallback(
    (lineId: string, tokenIndex: number) => {
      setDoc((current) => {
        if (!current) return current;
        const result = splitLine(current, lineId, tokenIndex);
        caretRef.current = result.caret;
        return result.doc;
      });
    },
    []
  );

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

  return (
    <>
      <div className="topbar">
        <div className="topbar-inner">
          <h1 className="wordmark">字幕編輯器</h1>
          {doc && (
            <div className="actions">
              <button type="button" className="btn" onClick={startOver}>
                換一支影片
              </button>
            </div>
          )}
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
          <UploadPanel
            maxCharsPerLine={maxChars}
            linesPerElement={2}
            onElements={handlePipelineElements}
          />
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

            {doc.map((block, index) => (
              <BlockCard
                key={block.id}
                block={block}
                index={index}
                timing={timings[index]}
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
