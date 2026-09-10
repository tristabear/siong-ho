"use client";

import { useEffect, useRef, useState } from "react";
import type { Line } from "@/lib/tokens";
import { lineText, tokenIndexFromStringIndex } from "@/lib/tokens";

type Props = {
  line: Line;
  maxChars: number;
  registerRef: (lineId: string, el: HTMLTextAreaElement | null) => void;
  onChangeText: (lineId: string, nextText: string) => void;
  onSplit: (lineId: string, tokenIndex: number) => void;
  onMergeBackwards: (lineId: string) => void;
  onPasteMultiline: (lineId: string, text: string) => void;
};

export default function LineRow({
  line,
  maxChars,
  registerRef,
  onChangeText,
  onSplit,
  onMergeBackwards,
  onPasteMultiline,
}: Props) {
  const ref = useRef<HTMLTextAreaElement | null>(null);
  const mirror = useRef<HTMLDivElement | null>(null);
  const composing = useRef(false);
  // While an IME composition is in progress we don't commit to document
  // state (see below), but the textarea stays a controlled element - React
  // reapplies its last-rendered value on every native input event, which
  // would otherwise silently revert each keystroke of the composition. This
  // mirrors the live DOM text back into the controlled value so React has
  // nothing to revert.
  const [draft, setDraft] = useState<string | null>(null);
  const text = draft ?? lineText(line);
  const count = line.tokens.length;
  const over = count > maxChars;

  // Grow to fit rather than scrolling inside a fixed box.
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    el.style.height = "auto";
    el.style.height = `${el.scrollHeight}px`;
    if (mirror.current) mirror.current.style.height = `${el.scrollHeight}px`;
  }, [text]);

  return (
    <div className="line-row">
      <div className="line-field">
        {/* The visible text. The textarea on top is transparent, so that
            characters with no source timing can be marked individually -
            something a textarea cannot do on its own. */}
        <div className="line-mirror" ref={mirror} aria-hidden="true">
          {draft !== null
            ? draft
            : line.tokens.map((tk, i) => (
                <span key={i} className={tk.s === null ? "untimed" : undefined}>
                  {tk.t}
                </span>
              ))}
          {"​"}
        </div>
        <textarea
          ref={(el) => {
            ref.current = el;
            registerRef(line.id, el);
          }}
          className="line-input"
          value={text}
          rows={1}
          spellCheck={false}
          autoComplete="off"
          aria-label="字幕文字"
          // While an IME is composing we deliberately let the DOM own the text
          // and avoid re-rendering, otherwise the controlled value fights the
          // candidate window and drops characters mid-word.
          onCompositionStart={() => {
            composing.current = true;
          }}
          onCompositionEnd={(e) => {
            composing.current = false;
            const value = e.currentTarget.value;
            setDraft(null);
            onChangeText(line.id, value);
          }}
          onChange={(e) => {
            const value = e.currentTarget.value;
            if (composing.current) {
              setDraft(value);
              return;
            }
            if (value.includes("\n")) {
              onPasteMultiline(line.id, value);
              return;
            }
            onChangeText(line.id, value);
          }}
          onKeyDown={(e) => {
            if (composing.current) return;
            const el = e.currentTarget;

            if (e.key === "Enter") {
              e.preventDefault();
              const at = tokenIndexFromStringIndex(line.tokens, el.selectionStart ?? 0);
              onSplit(line.id, at);
              return;
            }

            if (
              e.key === "Backspace" &&
              el.selectionStart === 0 &&
              el.selectionEnd === 0
            ) {
              e.preventDefault();
              onMergeBackwards(line.id);
            }
          }}
        />
      </div>
      <span
        className="counter"
        data-over={over}
        title={over ? `${count} 字，超過 ${maxChars} 字上限` : `${count} 字`}
      >
        {count}
      </span>
    </div>
  );
}
