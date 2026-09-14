/**
 * Timing-preservation tests. Run with: npm test
 * (Node's built-in test runner + native TypeScript type stripping.)
 */
import test from "node:test";
import assert from "node:assert/strict";

import type { Token } from "./tokens.ts";
import { retokenize, lineText, makeLine, untimedTokens, tokenIndexFromStringIndex } from "./tokens.ts";
import {
  deriveProjectTitle,
  docFromElements,
  splitLine,
  mergeLineBackwards,
  breakBlockAtLine,
  mergeBlockUp,
  editLine,
  isCaptionDoc,
  isElementJson,
  splitLineIntoNewBlock,
} from "./document.ts";
import { blockTiming, resolveTimings, buildSrt, formatSrtTime, findIssues } from "./timing.ts";

const timed = (text: string, from = 0, step = 0.1): Token[] =>
  Array.from(text).map((t, i) => ({ t, s: +(from + i * step).toFixed(3), e: +(from + (i + 1) * step).toFixed(3) }));

const sampleElements = [
  {
    lines: ["可是他都沒有", "告訴市民"],
    line_chars: [
      timed("可是他都沒有", 0.14).map((tk) => ({ t: tk.t, s: tk.s as number, e: tk.e as number })),
      timed("告訴市民", 0.74).map((tk) => ({ t: tk.t, s: tk.s as number, e: tk.e as number })),
    ],
  },
  {
    lines: ["到底他憑什麼"],
    line_chars: [timed("到底他憑什麼", 1.3).map((tk) => ({ t: tk.t, s: tk.s as number, e: tk.e as number }))],
  },
];

test("loads Milestone 3 elements with per-character timing", () => {
  assert.ok(isElementJson(sampleElements));
  const doc = docFromElements(sampleElements);
  assert.equal(doc.length, 2);
  assert.equal(lineText(doc[0].lines[0]), "可是他都沒有");
  assert.equal(doc[0].lines[0].tokens[0].s, 0.14);
});

test("loads elements without line_chars as untimed rather than inventing timing", () => {
  const doc = docFromElements([{ lines: ["沒有時間資料"] }]);
  assert.ok(doc[0].lines[0].tokens.every((tk) => tk.s === null && tk.e === null));
  assert.deepEqual(blockTiming(doc[0]), { start: null, end: null });
});

test("retokenize preserves timestamps of untouched characters", () => {
  const before = timed("可是他都沒有", 0.14);
  // Replace the middle character only.
  const after = retokenize(before, "可是她都沒有");

  assert.equal(after.length, 6);
  assert.equal(after.map((tk) => tk.t).join(""), "可是她都沒有");
  // Untouched head and tail keep their exact original timestamps.
  assert.deepEqual(after[0], before[0]);
  assert.deepEqual(after[1], before[1]);
  assert.deepEqual(after[3], before[3]);
  assert.deepEqual(after[5], before[5]);
  // The edited character has no source timing and must not fake one.
  assert.equal(after[2].s, null);
  assert.equal(after[2].e, null);
});

test("retokenize handles insertion and deletion without shifting neighbours", () => {
  const before = timed("台北市", 2.0);
  const inserted = retokenize(before, "台北新市");
  assert.deepEqual(inserted[0], before[0]);
  assert.deepEqual(inserted[1], before[1]);
  assert.equal(inserted[2].s, null);
  assert.deepEqual(inserted[3], before[2]);

  const deleted = retokenize(before, "台市");
  assert.deepEqual(deleted[0], before[0]);
  assert.deepEqual(deleted[1], before[2]);
});

test("splitting a line looks up the existing timestamp at the split point", () => {
  const doc = docFromElements(sampleElements);
  const original = doc[0].lines[0].tokens;
  const { doc: next, caret } = splitLine(doc, doc[0].lines[0].id, 3);

  assert.equal(next[0].lines.length, 3);
  assert.equal(lineText(next[0].lines[0]), "可是他");
  assert.equal(lineText(next[0].lines[1]), "都沒有");
  // The new line starts at the timestamp the character already had.
  assert.equal(next[0].lines[1].tokens[0].s, original[3].s);
  assert.equal(caret?.tokenIndex, 0);
  // Nothing was recomputed anywhere in the split.
  const flat = next[0].lines.flatMap((l) => l.tokens);
  assert.deepEqual(flat.slice(0, 6), original);
});

test("splitting into a new caption moves the tail out, timestamps intact", () => {
  const doc = docFromElements(sampleElements);
  const original = doc[0].lines[0].tokens;
  const { doc: next, caret } = splitLineIntoNewBlock(doc, doc[0].lines[0].id, 3);

  // Block 0 keeps the head; a new block holds the tail plus what followed.
  assert.equal(next.length, 3);
  assert.equal(lineText(next[0].lines[0]), "可是他");
  assert.equal(lineText(next[1].lines[0]), "都沒有");
  assert.equal(lineText(next[1].lines[1]), "告訴市民");
  // The new caption starts at the timestamp that character already had.
  assert.equal(next[1].lines[0].tokens[0].s, original[3].s);
  assert.equal(caret?.lineId, next[1].lines[0].id);

  // Same tokens, only regrouped.
  const before = doc.flatMap((b) => b.lines.flatMap((l) => l.tokens));
  const after = next.flatMap((b) => b.lines.flatMap((l) => l.tokens));
  assert.deepEqual(after, before);
});

test("merging lines concatenates tokens and keeps every timestamp", () => {
  const doc = docFromElements(sampleElements);
  const before = doc[0].lines.flatMap((l) => l.tokens);
  const { doc: next, caret } = mergeLineBackwards(doc, doc[0].lines[1].id);

  assert.equal(next[0].lines.length, 1);
  assert.deepEqual(next[0].lines[0].tokens, before);
  assert.equal(caret?.tokenIndex, 6);
});

test("backspace at the start of a block merges the two blocks", () => {
  const doc = docFromElements(sampleElements);
  const { doc: next } = mergeLineBackwards(doc, doc[1].lines[0].id);
  assert.equal(next.length, 1);
  assert.equal(lineText(next[0].lines[1]), "告訴市民到底他憑什麼");
  assert.equal(next[0].lines[1].tokens[4].s, 1.3);
});

test("block break and merge are inverse and lossless", () => {
  const doc = docFromElements(sampleElements);
  const broken = breakBlockAtLine(doc, 0, 1);
  assert.equal(broken.length, 3);
  assert.equal(broken[0].lines.length, 1);
  assert.equal(broken[1].lines.length, 1);

  const merged = mergeBlockUp(broken, 1);
  assert.equal(merged.length, 2);
  assert.deepEqual(
    merged[0].lines.flatMap((l) => l.tokens),
    doc[0].lines.flatMap((l) => l.tokens)
  );
});

test("block timing reads first and last timed character", () => {
  const doc = docFromElements(sampleElements);
  const t = blockTiming(doc[0]);
  assert.equal(t.start, 0.14);
  assert.equal(t.end, 1.14);
});

test("block timing ignores untimed characters at the edges", () => {
  let doc = docFromElements(sampleElements);
  // Prepend and append user-typed text around real content.
  doc = editLine(doc, doc[0].lines[0].id, retokenize(doc[0].lines[0].tokens, "啊可是他都沒有嗎"));
  const t = blockTiming(doc[0]);
  assert.equal(t.start, 0.14, "start still comes from the first genuinely timed character");
  assert.equal(t.end, 1.14);
});

test("fully untimed blocks are flagged and only then borrow a span", () => {
  const doc = docFromElements([
    sampleElements[0],
    { lines: ["全新的字幕"] },
    sampleElements[1],
  ]);
  const timings = resolveTimings(doc);

  assert.equal(timings[0].derived, false);
  assert.equal(timings[1].derived, true);
  assert.equal(timings[1].start, 1.14, "borrows the previous block's end");
  assert.equal(timings[1].end, 1.3, "borrows the next block's start");
  assert.equal(timings[2].derived, false);

  const issues = findIssues(doc, timings);
  assert.ok(issues.some((i) => i.blockIndex === 1 && i.kind === "derived"));
});

test("a long run of implausibly short character durations is flagged", () => {
  // 0.01s/char, well past a normal speaking pace and long enough (8
  // characters) to be the "rushed through a chunk" signature, not just
  // one or two genuinely fast syllables.
  const doc = docFromElements([{ lines: ["這句話被壓縮到很短"], line_chars: [timed("這句話被壓縮到很短", 0, 0.01)] }]);
  const issues = findIssues(doc, resolveTimings(doc));

  assert.ok(issues.some((i) => i.blockIndex === 0 && i.kind === "maybe-misaligned"));
});

test("a couple of genuinely fast characters is not flagged", () => {
  const doc = docFromElements([{ lines: ["快快慢慢慢慢慢"], line_chars: [
    [...timed("快快", 0, 0.01), ...timed("慢慢慢慢慢", 0.02, 0.1)],
  ] }]);
  const issues = findIssues(doc, resolveTimings(doc));

  assert.ok(!issues.some((i) => i.kind === "maybe-misaligned"));
});

test("a suspicious run spanning a block boundary flags both blocks", () => {
  const doc = docFromElements([
    { lines: ["前段被壓縮"], line_chars: [timed("前段被壓縮", 0, 0.01)] },
    { lines: ["後段也被壓縮"], line_chars: [timed("後段也被壓縮", 0.05, 0.01)] },
  ]);
  const issues = findIssues(doc, resolveTimings(doc));

  assert.ok(issues.some((i) => i.blockIndex === 0 && i.kind === "maybe-misaligned"));
  assert.ok(issues.some((i) => i.blockIndex === 1 && i.kind === "maybe-misaligned"));
});

test("SRT export is standard and chronological", () => {
  const doc = docFromElements(sampleElements);
  const srt = buildSrt(doc, resolveTimings(doc));
  assert.equal(
    srt,
    "1\n00:00:00,140 --> 00:00:01,140\n可是他都沒有\n告訴市民\n\n" +
      "2\n00:00:01,300 --> 00:00:01,900\n到底他憑什麼\n"
  );
});

test("SRT ends with a single newline, no stray empty block", () => {
  const doc = docFromElements(sampleElements);
  const srt = buildSrt(doc, resolveTimings(doc));
  assert.ok(srt.endsWith("\n"));
  assert.ok(!srt.endsWith("\n\n"), "a trailing blank line leaves an empty cue block");
  // Every block a strict parser would see must be a real cue.
  const blocks = srt.split(/\n\n/);
  assert.equal(blocks.length, 2);
  assert.ok(blocks.every((b) => /^\d+\n/.test(b)));
});

test("a degenerate span becomes a readable cue rather than a 1ms flash", () => {
  const doc = docFromElements([{ lines: ["新字幕"] }]);
  const timings = resolveTimings(doc);
  const srt = buildSrt(doc, [{ start: 5, end: 5, derived: true }]);
  assert.match(srt, /00:00:05,000 --> 00:00:05,500/);
  assert.ok(timings.length === 1);
});

test("SRT time formatting rolls over minutes and hours", () => {
  assert.equal(formatSrtTime(0), "00:00:00,000");
  assert.equal(formatSrtTime(61.5), "00:01:01,500");
  assert.equal(formatSrtTime(3661.007), "01:01:01,007");
});

test("empty blocks are dropped from the SRT, not exported blank", () => {
  const doc = docFromElements([sampleElements[0], { lines: ["  "] }]);
  const srt = buildSrt(doc, resolveTimings(doc));
  assert.equal((srt.match(/-->/g) ?? []).length, 1);
});

test("caret index conversion survives astral characters", () => {
  const tokens = makeLine([
    { t: "台", s: null, e: null },
    { t: "🙂", s: null, e: null },
    { t: "北", s: null, e: null },
  ]).tokens;
  // "🙂" is two UTF-16 units, so string index 3 is token index 2.
  assert.equal(tokenIndexFromStringIndex(tokens, 3), 2);
});

test("project title is drawn from the transcript, not the file name", () => {
  const doc = docFromElements([{ lines: ["台北車站怎麼走"] }, { lines: ["謝謝提醒"] }]);
  assert.equal(deriveProjectTitle(doc), "台北車站怎麼走 謝謝提醒");
});

test("project title truncates long text on a code point boundary, not mid-surrogate-pair", () => {
  const longLine = "一二三四五六七八九十一二三四五六七八九十🙂多出來的字";
  const doc = [{ id: "b1", lines: [makeLine(untimedTokens(longLine))] }];
  const title = deriveProjectTitle(doc, 21);
  assert.equal(title, "一二三四五六七八九十一二三四五六七八九十🙂…");
});

test("project title falls back to empty for a doc with no text yet", () => {
  const doc = docFromElements([{ lines: ["   "] }]);
  assert.equal(deriveProjectTitle(doc), "");
});

test("isCaptionDoc accepts a saved project's own Block[] shape", () => {
  const doc = docFromElements([{ lines: ["台北車站"] }]);
  assert.equal(isCaptionDoc(doc), true);
});

test("isCaptionDoc rejects pipeline ElementJson — the bug that made loadProject silently no-op", () => {
  // A saved project's `elements` column holds Block[] (lines are Line
  // objects with a tokens array), not ElementJson (lines are plain
  // strings). loadProject once ran isElementJson()/docFromElements() on
  // real Block[] data, which always failed this shape check and returned
  // early — after already collapsing the project list — so clicking a
  // saved project looked like it just closed the list and did nothing.
  const elementJson = [{ lines: ["台北車站"] }];
  assert.equal(isCaptionDoc(elementJson), false);
});
