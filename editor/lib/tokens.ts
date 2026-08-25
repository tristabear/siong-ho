/**
 * Token model for caption editing.
 *
 * The atomic unit is a single character carrying the timestamp it was
 * given by the alignment stage (Milestone 2). Timestamps are source data
 * (DECISIONS.md #3): they are looked up and carried around, never
 * recomputed from character positions or durations.
 *
 * A character the user typed has no source timing, so its s/e are null.
 * Null timing is honest missing data - it is never back-filled by
 * interpolation at edit time, only resolved at export (see timing.ts).
 */

export type Token = {
  t: string;
  s: number | null;
  e: number | null;
};

export type Line = { id: string; tokens: Token[] };
export type Block = { id: string; lines: Line[] };

let counter = 0;
/** Deterministic ids - no Date.now()/random, so SSR and client agree. */
export function newId(prefix: string): string {
  return `${prefix}${++counter}`;
}

/** Split into code points, so astral characters stay intact. */
export function untimedTokens(text: string): Token[] {
  return Array.from(text).map((t) => ({ t, s: null, e: null }));
}

export function lineText(line: Line): string {
  return line.tokens.map((tk) => tk.t).join("");
}

export function makeLine(tokens: Token[]): Line {
  return { id: newId("l"), tokens };
}

export function makeBlock(lines: Line[]): Block {
  return { id: newId("b"), lines };
}

/**
 * Tokens are code points but textarea selectionStart counts UTF-16 code
 * units, so the two indices diverge on astral characters. These convert
 * between them exactly rather than assuming 1:1.
 */
export function tokenIndexFromStringIndex(tokens: Token[], strIndex: number): number {
  let consumed = 0;
  for (let i = 0; i < tokens.length; i++) {
    if (consumed >= strIndex) return i;
    consumed += tokens[i].t.length;
  }
  return tokens.length;
}

export function stringIndexFromTokenIndex(tokens: Token[], tokenIndex: number): number {
  let consumed = 0;
  for (let i = 0; i < Math.min(tokenIndex, tokens.length); i++) {
    consumed += tokens[i].t.length;
  }
  return consumed;
}

/**
 * Re-tokenize a line after a freeform text edit, preserving the original
 * timestamps of every character the edit did not touch.
 *
 * Matches the longest common prefix and suffix between old and new text;
 * those characters keep their existing tokens (and therefore their exact
 * source timestamps). Only the changed middle becomes new untimed tokens.
 * This is what makes typing, deleting and pasting mid-line non-destructive
 * to the surrounding timing.
 */
export function retokenize(oldTokens: Token[], nextText: string): Token[] {
  const a = oldTokens.map((tk) => tk.t);
  const b = Array.from(nextText);

  if (a.length === b.length && a.every((c, i) => c === b[i])) return oldTokens;
  if (a.length === 0) return untimedTokens(nextText);
  if (b.length === 0) return [];

  // Trim the common ends first: it makes the table below tiny for the
  // common case (typing one character) and is exact on its own there.
  const maxPrefix = Math.min(a.length, b.length);
  let prefix = 0;
  while (prefix < maxPrefix && a[prefix] === b[prefix]) prefix++;

  const maxSuffix = Math.min(a.length - prefix, b.length - prefix);
  let suffix = 0;
  while (suffix < maxSuffix && a[a.length - 1 - suffix] === b[b.length - 1 - suffix]) suffix++;

  const head = oldTokens.slice(0, prefix);
  const tail = oldTokens.slice(oldTokens.length - suffix);
  const midOld = oldTokens.slice(prefix, oldTokens.length - suffix);
  const midNew = b.slice(prefix, b.length - suffix);

  return [...head, ...alignMiddle(midOld, midNew), ...tail];
}

/**
 * Longest-common-subsequence alignment of the changed region. Every
 * character that survives the edit keeps the exact token - and so the exact
 * timestamp - it already had, even when the edit touched both ends at once.
 * LCS matches in order, so preserved timestamps stay monotonic.
 */
function alignMiddle(oldTokens: Token[], nextChars: string[]): Token[] {
  const n = oldTokens.length;
  const m = nextChars.length;
  if (n === 0) return nextChars.map((t) => ({ t, s: null, e: null }));
  if (m === 0) return [];

  // Pathologically large edits (a huge paste) fall back to treating the
  // region as entirely new rather than building a giant table.
  if (n * m > 250_000) return nextChars.map((t) => ({ t, s: null, e: null }));

  const a = oldTokens.map((tk) => tk.t);
  const dp: Uint32Array[] = Array.from({ length: n + 1 }, () => new Uint32Array(m + 1));
  for (let i = n - 1; i >= 0; i--) {
    for (let j = m - 1; j >= 0; j--) {
      dp[i][j] =
        a[i] === nextChars[j]
          ? dp[i + 1][j + 1] + 1
          : Math.max(dp[i + 1][j], dp[i][j + 1]);
    }
  }

  const out: Token[] = [];
  let i = 0;
  let j = 0;
  while (i < n && j < m) {
    if (a[i] === nextChars[j]) {
      out.push(oldTokens[i]);
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      i++; // character was deleted
    } else {
      out.push({ t: nextChars[j], s: null, e: null }); // character was typed
      j++;
    }
  }
  while (j < m) {
    out.push({ t: nextChars[j], s: null, e: null });
    j++;
  }
  return out;
}

/** Split one line into two at a token index. Timestamps just travel along. */
export function splitLineTokens(line: Line, tokenIndex: number): [Line, Line] {
  const clamped = Math.max(0, Math.min(tokenIndex, line.tokens.length));
  return [makeLine(line.tokens.slice(0, clamped)), makeLine(line.tokens.slice(clamped))];
}

export function concatLines(a: Line, b: Line): Line {
  return { id: a.id, tokens: [...a.tokens, ...b.tokens] };
}
