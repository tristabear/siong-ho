/**
 * Header-safety tests for the x-user-glossary encoding. Run with: npm test
 * (Node's built-in test runner + native TypeScript type stripping.)
 *
 * These exist because a per-user glossary is, in practice, entirely CJK, and
 * raw `JSON.stringify` output of CJK cannot be an HTTP header value at all.
 * The failure was invisible in review: the thrown TypeError was swallowed by
 * pipeline-client's catch-all and reported to the user as "service
 * unavailable". So each test below asserts against the real `Headers`
 * validation `fetch` runs, not against the shape of the escaped string.
 */
import test from "node:test";
import assert from "node:assert/strict";

import { asciiSafeJSON } from "./ascii-json.ts";

const REAL_GLOSSARY = { 督發局: "都發局" };

test("raw JSON.stringify of a CJK glossary is rejected by Headers (the bug)", () => {
  // Guard rail: if this ever stops throwing, the fix below is load-bearing
  // for a reason that no longer exists and should be re-examined.
  assert.throws(
    () => new Headers({ "x-user-glossary": JSON.stringify(REAL_GLOSSARY) }),
    TypeError
  );
});

test("asciiSafeJSON output is accepted by Headers", () => {
  assert.doesNotThrow(
    () => new Headers({ "x-user-glossary": asciiSafeJSON(REAL_GLOSSARY) })
  );
});

test("asciiSafeJSON output survives a Headers round trip unchanged", () => {
  const encoded = asciiSafeJSON(REAL_GLOSSARY);
  const headers = new Headers({ "x-user-glossary": encoded });
  assert.equal(headers.get("x-user-glossary"), encoded);
  // ...and is still the same JSON document after the trip.
  assert.deepEqual(JSON.parse(headers.get("x-user-glossary")!), REAL_GLOSSARY);
});

test("asciiSafeJSON emits pure ASCII", () => {
  const encoded = asciiSafeJSON({ 督發局: "都發局", 言究: "研究", plain: "ok" });
  assert.match(encoded, /^[\x20-\x7e]*$/);
});

test("asciiSafeJSON matches Python's json.dumps(ensure_ascii=True) escaping", () => {
  // Lowercase hex, 4 digits, \u-prefixed — what json.loads reads back.
  assert.equal(asciiSafeJSON(REAL_GLOSSARY), '{"\\u7763\\u767c\\u5c40":"\\u90fd\\u767c\\u5c40"}');
});

test("asciiSafeJSON preserves non-BMP characters as surrogate pairs", () => {
  // Python's ensure_ascii also escapes astral chars as a surrogate pair, and
  // JSON.parse/json.loads both recombine them.
  const value = { "\u{1f600}": "emoji" };
  const encoded = asciiSafeJSON(value);
  assert.equal(encoded, '{"\\ud83d\\ude00":"emoji"}');
  assert.deepEqual(JSON.parse(encoded), value);
  assert.doesNotThrow(() => new Headers({ "x-user-glossary": encoded }));
});

test("a maxed-out 100-entry CJK glossary still fits the request-header budget", () => {
  // Sized against the ~16KB uvicorn/h11 request-head limit the header travels
  // in. See MAX_ENTRIES_PER_USER in app/api/glossary/route.ts.
  const glossary: Record<string, string> = {};
  for (let i = 0; i < 100; i++) {
    glossary[`督發局處科員${i}`] = `都發局處科員${i}`;
  }
  const encoded = asciiSafeJSON(glossary);
  assert.doesNotThrow(() => new Headers({ "x-user-glossary": encoded }));
  assert.ok(
    encoded.length < 12 * 1024,
    `escaped glossary header was ${encoded.length} bytes, leaving too little of the 16KB head budget for the other headers`
  );
});
