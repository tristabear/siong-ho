/**
 * JSON encoding that is safe to put in an HTTP header value.
 *
 * This lives in its own module (rather than inside lib/server/pipeline-client.ts,
 * its only caller) purely so it is testable: pipeline-client.ts starts with
 * `import "server-only"`, a specifier that only Next's bundler can resolve, so
 * nothing in that file can be imported by `npm test`'s plain `node --test`.
 */

/**
 * `JSON.stringify`, then escape every non-ASCII character as `\uXXXX` — the
 * same output shape as Python's `json.dumps(..., ensure_ascii=True)`.
 *
 * HTTP header values must be ByteStrings (U+0000-U+00FF); WHATWG `fetch`
 * throws a `TypeError` for any character above that range. A glossary of CJK
 * terms is entirely above it, so passing raw `JSON.stringify` output as a
 * header value made every upload fail. The escaped form is pure ASCII and
 * still round-trips through Python's `json.loads` back to the original
 * characters, so the consumer needs no change.
 *
 * Escaping starts at U+0080 rather than U+0100 because header-value
 * validation is stricter than the ByteString range alone.
 */
export function asciiSafeJSON(value: unknown): string {
  return JSON.stringify(value).replace(
    /[-￿]/g,
    (c) => "\\u" + c.charCodeAt(0).toString(16).padStart(4, "0")
  );
}
