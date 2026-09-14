/**
 * Deriving block timings from token timestamps, and exporting.
 *
 * A block's start/end are read off the first and last characters in it
 * that actually carry source timing. Nothing is averaged, stretched or
 * recomputed from character counts.
 *
 * A block can legitimately end up with no timed characters at all (the
 * user typed a whole new caption). That is reported as `derived`, and only
 * at export time is it given a span borrowed from its neighbours - so the
 * SRT is still valid, and the UI can tell you exactly which cues are not
 * backed by real alignment data.
 */

import type { Block } from "./tokens.ts";
import { lineText } from "./tokens.ts";
import type { CaptionDoc } from "./document.ts";
import { blockText } from "./document.ts";

export type BlockTiming = {
  start: number | null;
  end: number | null;
};

export type ResolvedTiming = {
  start: number;
  end: number;
  derived: boolean;
};

export function blockTiming(block: Block): BlockTiming {
  let start: number | null = null;
  let end: number | null = null;

  for (const line of block.lines) {
    for (const tk of line.tokens) {
      if (tk.s !== null && start === null) start = tk.s;
      if (tk.e !== null) end = tk.e;
    }
  }
  return { start, end };
}

const FALLBACK_CUE_SECONDS = 1.5;

/**
 * Fill in spans for blocks that carry no source timing, using the
 * surrounding blocks. Only ever applied to blocks that had nothing to
 * read - blocks with real timing are passed through untouched.
 */
export function resolveTimings(doc: CaptionDoc): ResolvedTiming[] {
  const intrinsic = doc.map(blockTiming);
  const resolved: ResolvedTiming[] = [];

  for (let i = 0; i < doc.length; i++) {
    const { start, end } = intrinsic[i];

    if (start !== null && end !== null) {
      resolved.push({ start, end, derived: false });
      continue;
    }

    let prevEnd: number | null = null;
    for (let j = i - 1; j >= 0; j--) {
      if (intrinsic[j].end !== null) {
        prevEnd = intrinsic[j].end;
        break;
      }
    }
    let nextStart: number | null = null;
    for (let j = i + 1; j < doc.length; j++) {
      if (intrinsic[j].start !== null) {
        nextStart = intrinsic[j].start;
        break;
      }
    }

    const s = start ?? prevEnd ?? (nextStart !== null ? Math.max(0, nextStart - FALLBACK_CUE_SECONDS) : 0);
    const e = end ?? nextStart ?? s + FALLBACK_CUE_SECONDS;
    resolved.push({ start: s, end: Math.max(e, s), derived: true });
  }

  return resolved;
}

export type TimingIssue = {
  blockIndex: number;
  kind: "derived" | "empty-span" | "out-of-order" | "no-text" | "maybe-misaligned";
  message: string;
};

// The alignment stage occasionally rushes through a stretch of characters
// at close to its per-frame floor (a several-second phrase squeezed into a
// fraction of a second), then leaves an oversized gap right after - a
// known, unresolved cost of running alignment in bounded-length chunks
// rather than over a whole recording at once (see transcribe.py's
// MAX_ALIGN_SEGMENT_SECONDS). It is not detectable from the text or from
// any one character alone, only from a run of consecutive characters all
// pinned to an implausibly short span - a normal fast syllable or two
// looks the same as one, so this only fires on a sustained run.
const SUSPICIOUS_RUN_MAX_DURATION = 0.03; // seconds per character
const SUSPICIOUS_RUN_MIN_LENGTH = 6; // consecutive characters

/** Block indices containing any part of a suspicious run - a run can span
 *  a block boundary if that's where chunker.py happened to break the
 *  line, so this walks the whole document's tokens in order rather than
 *  one block at a time. */
function findSuspiciousBlocks(doc: CaptionDoc): Set<number> {
  const flagged = new Set<number>();
  let run: number[] = [];

  const flushRun = () => {
    if (run.length >= SUSPICIOUS_RUN_MIN_LENGTH) run.forEach((b) => flagged.add(b));
    run = [];
  };

  doc.forEach((block, blockIndex) => {
    for (const line of block.lines) {
      for (const tk of line.tokens) {
        const duration = tk.s !== null && tk.e !== null ? tk.e - tk.s : null;
        if (duration !== null && duration <= SUSPICIOUS_RUN_MAX_DURATION) {
          run.push(blockIndex);
        } else {
          flushRun();
        }
      }
    }
  });
  flushRun();

  return flagged;
}

export function findIssues(doc: CaptionDoc, timings: ResolvedTiming[]): TimingIssue[] {
  const issues: TimingIssue[] = [];
  const suspicious = findSuspiciousBlocks(doc);

  doc.forEach((block, i) => {
    const t = timings[i];
    if (!blockText(block).trim()) {
      issues.push({ blockIndex: i, kind: "no-text", message: "Empty caption" });
      return;
    }
    if (t.derived) {
      issues.push({
        blockIndex: i,
        kind: "derived",
        message: "No original timing - span borrowed from neighbours",
      });
    }
    if (t.end <= t.start) {
      issues.push({ blockIndex: i, kind: "empty-span", message: "Start and end are the same" });
    }
    if (i > 0 && t.start < timings[i - 1].start) {
      issues.push({ blockIndex: i, kind: "out-of-order", message: "Starts before the previous caption" });
    }
    if (suspicious.has(i)) {
      issues.push({
        blockIndex: i,
        kind: "maybe-misaligned",
        message: "這裡聽不清楚，可能時間會跑掉 /ᐠ._. ྀིマ",
      });
    }
  });

  return issues;
}

function pad(value: number, width: number): string {
  return String(Math.floor(value)).padStart(width, "0");
}

export function formatSrtTime(seconds: number): string {
  const total = Math.max(0, Math.round(seconds * 1000));
  const ms = total % 1000;
  const totalSeconds = (total - ms) / 1000;
  const s = totalSeconds % 60;
  const totalMinutes = (totalSeconds - s) / 60;
  const m = totalMinutes % 60;
  const h = (totalMinutes - m) / 60;
  return `${pad(h, 2)}:${pad(m, 2)}:${pad(s, 2)},${pad(ms, 3)}`;
}

export function formatClock(seconds: number): string {
  const total = Math.max(0, Math.round(seconds * 1000));
  const ms = total % 1000;
  const totalSeconds = (total - ms) / 1000;
  const s = totalSeconds % 60;
  const m = (totalSeconds - s) / 60;
  return `${pad(m, 2)}:${pad(s, 2)}.${pad(ms, 3)}`;
}

/**
 * Standard SRT. Cues are emitted in chronological order, which is what the
 * format requires; blocks whose order was disturbed by editing are sorted
 * here and reported through findIssues rather than silently left broken.
 */
/** A cue shorter than this is unreadable and some players reject it, so a
 *  degenerate span is widened rather than emitted as a 1ms flash. */
const MIN_CUE_SECONDS = 0.5;

export function buildSrt(doc: CaptionDoc, timings: ResolvedTiming[]): string {
  const cues = doc
    .map((block, i) => ({ text: blockText(block).trim(), ...timings[i] }))
    .filter((cue) => cue.text.length > 0)
    .sort((a, b) => a.start - b.start || a.end - b.end);

  // One blank line between cues and a single newline at the end - an extra
  // trailing blank line leaves a stray empty block that stricter parsers
  // trip over.
  return cues
    .map((cue, i) => {
      const end = cue.end > cue.start ? cue.end : cue.start + MIN_CUE_SECONDS;
      return `${i + 1}\n${formatSrtTime(cue.start)} --> ${formatSrtTime(end)}\n${cue.text}\n`;
    })
    .join("\n");
}

/**
 * Per-character timing for the edited text, as a sidecar to the SRT.
 * Standard SRT has no way to carry sub-cue timing, so anything that wants
 * per-word animation needs the data in its own file.
 */
export function buildWordTimings(doc: CaptionDoc, timings: ResolvedTiming[]) {
  return {
    format: "caption-tool/word-timings@1",
    units: "seconds",
    note: "Per-character timing from forced alignment. Characters added while editing have null start/end.",
    cues: doc
      .map((block, i) => ({
        index: i,
        start: timings[i].start,
        end: timings[i].end,
        derived_timing: timings[i].derived,
        lines: block.lines.map((line) => ({
          text: lineText(line),
          chars: line.tokens.map((tk) => ({ t: tk.t, s: tk.s, e: tk.e })),
        })),
      }))
      .filter((cue) => cue.lines.some((l) => l.text.trim().length > 0)),
  };
}
