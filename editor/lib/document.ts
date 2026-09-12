/**
 * Block/line structure operations for the caption document.
 *
 * Every operation here moves existing tokens between lines and blocks.
 * None of them touch a token's s/e values - splitting and merging is pure
 * regrouping, so the timing that comes out is always timing that was
 * looked up, never recalculated (DECISIONS.md #3).
 */

import type { Block, Line, Token } from "./tokens.ts";
import {
  concatLines,
  lineText,
  makeBlock,
  makeLine,
  splitLineTokens,
  untimedTokens,
} from "./tokens.ts";

export type CaptionDoc = Block[];

/** Where the caret should land after a structural edit. */
export type Caret = { lineId: string; tokenIndex: number };

export type EditResult = { doc: CaptionDoc; caret: Caret | null };

/** Milestone 3's element JSON. `line_chars` is optional so an older file
 *  (lines only, no per-character timing) still loads - it just comes in
 *  fully untimed, which the UI flags rather than silently faking. */
export type ElementJson = {
  lines: string[];
  line_chars?: { t: string; s: number; e: number }[][];
  start?: number;
  end?: number;
};

export function docFromElements(elements: ElementJson[]): CaptionDoc {
  return elements.map((el) =>
    makeBlock(
      el.lines.map((text, i) => {
        const chars = el.line_chars?.[i];
        if (!chars || chars.map((c) => c.t).join("") !== text) {
          // No timing for this line, or it disagrees with the text - do not
          // guess an alignment, just carry the text through untimed.
          return makeLine(untimedTokens(text));
        }
        return makeLine(chars.map((c) => ({ t: c.t, s: c.s, e: c.e })));
      })
    )
  );
}

export function isElementJson(value: unknown): value is ElementJson[] {
  return (
    Array.isArray(value) &&
    value.length > 0 &&
    value.every(
      (el) =>
        el &&
        typeof el === "object" &&
        Array.isArray((el as ElementJson).lines) &&
        (el as ElementJson).lines.every((l) => typeof l === "string")
    )
  );
}

/** A saved project's `elements` column holds the editor's own document
 *  shape (Block[]), not pipeline ElementJson — it's written straight from
 *  `doc` on autosave. Loading it back needs this guard, never
 *  isElementJson()/docFromElements(), which are for the pipeline's raw
 *  output only. */
export function isCaptionDoc(value: unknown): value is CaptionDoc {
  return (
    Array.isArray(value) &&
    value.every(
      (block) =>
        block &&
        typeof block === "object" &&
        Array.isArray((block as Block).lines) &&
        (block as Block).lines.every(
          (line) =>
            line &&
            typeof line === "object" &&
            Array.isArray((line as Line).tokens) &&
            (line as Line).tokens.every((tk) => tk && typeof tk.t === "string")
        )
    )
  );
}

function findLine(doc: CaptionDoc, lineId: string) {
  for (let b = 0; b < doc.length; b++) {
    for (let l = 0; l < doc[b].lines.length; l++) {
      if (doc[b].lines[l].id === lineId) return { b, l };
    }
  }
  return null;
}

/** Replace one line's text, preserving untouched characters' timestamps. */
export function editLine(doc: CaptionDoc, lineId: string, tokens: Token[]): CaptionDoc {
  return doc.map((block) => ({
    ...block,
    lines: block.lines.map((line) => (line.id === lineId ? { ...line, tokens } : line)),
  }));
}

/** Enter: split a line in two, both halves staying in the same block. */
export function splitLine(doc: CaptionDoc, lineId: string, tokenIndex: number): EditResult {
  const at = findLine(doc, lineId);
  if (!at) return { doc, caret: null };

  const block = doc[at.b];
  const [head, tail] = splitLineTokens(block.lines[at.l], tokenIndex);
  const lines = [...block.lines.slice(0, at.l), head, tail, ...block.lines.slice(at.l + 1)];
  const next = [...doc];
  next[at.b] = { ...block, lines };

  return { doc: next, caret: { lineId: tail.id, tokenIndex: 0 } };
}

/**
 * Backspace at the very start of a line: merge it into whatever precedes
 * it - the previous line in this block, or the last line of the previous
 * block (which also merges the two blocks).
 */
export function mergeLineBackwards(doc: CaptionDoc, lineId: string): EditResult {
  const at = findLine(doc, lineId);
  if (!at) return { doc, caret: null };

  const block = doc[at.b];
  const line = block.lines[at.l];

  if (at.l > 0) {
    const prev = block.lines[at.l - 1];
    const merged = concatLines(prev, line);
    const lines = [...block.lines.slice(0, at.l - 1), merged, ...block.lines.slice(at.l + 1)];
    const next = [...doc];
    next[at.b] = { ...block, lines };
    return { doc: next, caret: { lineId: merged.id, tokenIndex: prev.tokens.length } };
  }

  if (at.b === 0) return { doc, caret: null };

  const prevBlock = doc[at.b - 1];
  const prevLine = prevBlock.lines[prevBlock.lines.length - 1];
  const merged = concatLines(prevLine, line);
  const mergedBlock: Block = {
    ...prevBlock,
    lines: [...prevBlock.lines.slice(0, -1), merged, ...block.lines.slice(1)],
  };
  const next = [...doc.slice(0, at.b - 1), mergedBlock, ...doc.slice(at.b + 1)];
  return { doc: next, caret: { lineId: merged.id, tokenIndex: prevLine.tokens.length } };
}

/**
 * Enter, when the editor is set to start a new caption rather than a new
 * line: split the line and move the remainder into a block of its own.
 * Built from the two existing operations, so it moves tokens without
 * touching their timestamps exactly as they do.
 */
export function splitLineIntoNewBlock(
  doc: CaptionDoc,
  lineId: string,
  tokenIndex: number
): EditResult {
  const split = splitLine(doc, lineId, tokenIndex);
  if (!split.caret) return split;

  const at = findLine(split.doc, split.caret.lineId);
  if (!at) return split;

  return {
    doc: breakBlockAtLine(split.doc, at.b, at.l),
    caret: split.caret,
  };
}

/** Promote a line boundary into a block boundary. */
export function breakBlockAtLine(doc: CaptionDoc, blockIndex: number, lineIndex: number): CaptionDoc {
  const block = doc[blockIndex];
  if (!block || lineIndex <= 0 || lineIndex >= block.lines.length) return doc;
  const head = makeBlock(block.lines.slice(0, lineIndex));
  const tail = makeBlock(block.lines.slice(lineIndex));
  return [...doc.slice(0, blockIndex), head, tail, ...doc.slice(blockIndex + 1)];
}

/** Dissolve a block boundary: this block's lines join the previous block. */
export function mergeBlockUp(doc: CaptionDoc, blockIndex: number): CaptionDoc {
  if (blockIndex <= 0 || blockIndex >= doc.length) return doc;
  const prev = doc[blockIndex - 1];
  const merged: Block = { ...prev, lines: [...prev.lines, ...doc[blockIndex].lines] };
  return [...doc.slice(0, blockIndex - 1), merged, ...doc.slice(blockIndex + 1)];
}

export function deleteBlock(doc: CaptionDoc, blockIndex: number): CaptionDoc {
  return doc.filter((_, i) => i !== blockIndex);
}

/** Paste of multi-line text lands as multiple lines rather than a literal newline. */
export function explodeNewlines(doc: CaptionDoc, lineId: string, text: string): EditResult {
  const at = findLine(doc, lineId);
  if (!at) return { doc, caret: null };
  const parts = text.split(/\r?\n/);
  const block = doc[at.b];
  const newLines = parts.map((p) => makeLine(untimedTokens(p)));
  const lines = [...block.lines.slice(0, at.l), ...newLines, ...block.lines.slice(at.l + 1)];
  const next = [...doc];
  next[at.b] = { ...block, lines };
  const last = newLines[newLines.length - 1];
  return { doc: next, caret: { lineId: last.id, tokenIndex: last.tokens.length } };
}

export function blockText(block: Block): string {
  return block.lines.map(lineText).join("\n");
}

export function countChars(line: Line): number {
  return line.tokens.length;
}

/** A saved project's list title, generated from what the video is actually
 *  about rather than the uploaded file's name — phone exports routinely
 *  produce meaningless names like "Suila-Export-3E982605-….mp4". Falls
 *  back to the caller's own default (e.g. the file name) when there is no
 *  text yet to draw from. */
export function deriveProjectTitle(doc: CaptionDoc, maxLength = 24): string {
  const text = doc
    .flatMap((block) => block.lines.map(lineText))
    .join(" ")
    .replace(/\s+/g, " ")
    .trim();
  if (!text) return "";
  // Code points, not UTF-16 units — slicing mid-surrogate-pair would
  // produce an unpaired half and a broken glyph at the truncation point.
  const chars = Array.from(text);
  if (chars.length <= maxLength) return text;
  return chars.slice(0, maxLength).join("").trimEnd() + "…";
}
