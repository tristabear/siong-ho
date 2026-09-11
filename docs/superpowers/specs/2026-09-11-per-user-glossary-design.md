# Per-User Glossary — Design

## Context

`glossary.py` has always applied one shared, static `glossary.json` file to
every transcript, regardless of who ran the tool — there was only ever one
user (the author), so this was never a gap. Now that decision #7 gives the
app real per-user accounts (Supabase auth) and decision #7's own schema
already defines a `glossary_entries` table scoped to `user_id` with RLS,
"own glossary" is a real, differentiating reason to log in — but nothing
actually reads or writes that table yet. This spec wires it up.

This work was pulled forward ahead of a planned landing page (discussed
in conversation, not yet speced as its own document) specifically so that
page's login-benefits copy ("see your own glossary") is true when it
ships, not aspirational.

## Decision revisited

Whether an anonymous (not-logged-in) user should get any glossary
correction at all was an open question during design. Resolved: **yes,
anonymous jobs keep today's shared `glossary.json` unchanged** — decision
#7's "editor still works without login" extends to caption quality, not
just to being usable at all. Logged-in users get their own terms layered
on top of that same shared base, not instead of it — a personal glossary
is additive, not a replacement.

## Data flow

`glossary_entries` and its `users_own_glossary` RLS policy already exist
in `editor/supabase-schema.sql` from decision #7's original schema — no
migration needed here, only wiring:

1. `editor/app/api/pipeline/route.ts` already has an authenticated
   Supabase client (`createClient()` from `lib/supabase/server.ts`) and
   calls `supabase.auth.getUser()` the same way `api/projects/route.ts`
   already does. Before calling `startPipelineJob`, it additionally
   queries `glossary_entries` for the logged-in user (empty result — not
   an error — for an anonymous request, same as today's `getUser()`
   returning `null`).
2. If any entries exist, they're sent as a new `x-user-glossary` header
   (JSON-encoded `{source: target}` pairs) on the same outbound request
   `x-openai-key` already travels on — extending an existing, working
   pattern rather than restructuring the upload into multipart just to
   carry a small amount of structured data alongside the streamed video.
   Anonymous requests simply omit the header, identical to today.
3. **This header is never client-supplied.** The browser has no way to
   set it — only the Next.js route constructs it, server-side, from its
   own validated session. A malicious client cannot inject arbitrary
   correction strings or another user's terms by forging this header,
   since the Fly service only ever sees what Next.js decided to send
   after its own Supabase-backed auth check.

## Backend merge

`service/jobs.py`'s `_run` currently does `glossary = load_glossary()`
(the shared local file) and applies it unconditionally. It becomes:

```python
glossary = load_glossary()  # shared base — unchanged, still applies to everyone
if user_glossary:
    glossary = {**glossary, **user_glossary}  # personal terms win on conflict
```

`apply_glossary` itself (the character-level splice logic in
`glossary.py`) is untouched — it already just takes a `dict`, so it has no
idea or opinion about where that dict came from. Anonymous jobs are
byte-for-byte identical to today's behavior.

`service/main.py`'s `start_job` gains: read the optional `x-user-glossary`
header, `json.loads` it, pass through to `job_store.start()` as a new
`user_glossary: dict | None` parameter, threaded into `_run`.

**Size cap:** rather than silently truncating an oversized header at
request time (which would drop some of a user's corrections without them
knowing), the cap is enforced at write time — the glossary API (Section
below) rejects an insert past a fixed entry count per user (300, a round
number well past any realistic personal correction list — a personal
glossary is short proper-noun/homophone fixes, not a dictionary). This
keeps the header itself boundedly small without a separate silent-drop
failure mode.

## UI

**New page `editor/app/app/glossary/page.tsx`** (under the `/app` route
tree, consistent with the landing-page routing change): a list of the
user's `(source, target)` pairs with add and delete, reusing the existing
`panel`/`field`/`btn`/`btn-primary`/`btn-quiet` CSS classes already used
throughout `AuthPanel.tsx`/`ApiKeyGate.tsx` — no new visual design needed,
just the same building blocks. Redirects to `/app` (or shows a
"log in to manage your glossary" message) if visited while logged out,
since the table has nothing meaningful to show an anonymous session.

**New API routes**, mirroring `editor/app/api/projects/route.ts`'s
existing shape closely (same `supabase.auth.getUser()` guard, same
RLS-scoped queries, same 401-if-logged-out pattern):
- `GET /api/glossary` — list the current user's entries.
- `POST /api/glossary` — add one `{source, target}` pair; enforces the
  300-entry cap from above, rejecting with a clear error past it.
- `DELETE /api/glossary/[id]` — remove one entry, scoped by `user_id` via
  RLS the same way `api/projects/[id]/route.ts` already deletes are
  scoped.

**Entry point:** a link to `/app/glossary` appears in the tool's header,
shown only when logged in (an anonymous session has no glossary to
manage, so the link would be dead weight otherwise).

## Testing

- `service/jobs.py`: extend the existing stage-orchestration tests
  (`service/test_jobs.py`) with a case asserting the merge behavior —
  shared-only (no `user_glossary`), personal-adds-new-term, and
  personal-overrides-shared-term-on-conflict — three focused cases
  against the same `{**shared, **personal}` logic, not three redundant
  full-pipeline runs.
- `editor`: the new API routes follow `api/projects/route.ts`'s existing
  pattern closely enough that manual verification (create/list/delete
  through the new `/app/glossary` page, logged in and logged out) is
  proportionate — this project's existing test suite (`lib/*.test.ts`)
  covers caption-editing logic, not API route handlers, and these routes
  don't introduce new logic beyond what `api/projects/route.ts` already
  established as a working pattern.

## Open items for the implementation plan

- Exact wording for the "log in to manage your glossary" message on
  `/app/glossary` when visited logged-out — copy detail, not architecture.
- Whether `python glossary.py add "wrong" "right"`'s local-file CLI
  workflow (for the *shared* base list) stays as-is or gets folded into
  something else — out of scope here; this spec only adds the per-user
  layer on top of that unchanged shared list.
