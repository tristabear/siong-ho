# Per-User Glossary Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a logged-in user maintain their own glossary corrections (stored in the existing `glossary_entries` Supabase table), applied on top of the shared `glossary.json` corrections every anonymous and logged-in job already gets.

**Architecture:** Next.js already has an authenticated Supabase client on the upload route; before starting a job it fetches the caller's glossary entries and forwards them as a new `x-user-glossary` header — a server-to-server value the browser can never set itself — alongside the existing `x-openai-key` header. The Fly pipeline service merges that header's entries on top of its unchanged local `glossary.json` (`{**shared, **personal}`, personal wins conflicts) before applying corrections, exactly as it does today for anonymous jobs when no header is present. A new `/glossary` page and two API routes give a logged-in user CRUD over their own entries, mirroring the existing `/api/projects` pattern.

**Tech Stack:** FastAPI/Python (pipeline service, unchanged stack), Next.js route handlers + Supabase (`@supabase/supabase-js` via the existing `lib/supabase/server.ts`/`client.ts`), no new dependencies.

**Spec:** [docs/superpowers/specs/2026-09-11-per-user-glossary-design.md](../specs/2026-09-11-per-user-glossary-design.md)

## Global Constraints

- Anonymous jobs must be byte-for-byte unaffected — no `user_glossary`, no header, identical behavior to today.
- The `x-user-glossary` header is only ever set by the Next.js server after its own `supabase.auth.getUser()` check — never client-supplied, never trust a value from the browser.
- A logged-in user's personal terms merge **on top of** the shared `glossary.json`, not instead of it; personal terms win on a source-term conflict.
- Max 300 glossary entries per user, enforced at write time (`POST /api/glossary`), not by silently truncating the header later.
- `glossary_entries` already has RLS (`users_own_glossary` policy) from decision #7's original schema — no migration needed, and every query should still explicitly scope by `user_id` as defense in depth, matching the existing `/api/projects` routes' own convention of doing so despite RLS already covering it.
- The routing path is `/glossary`, not `/app/glossary` as the spec's forward-looking path suggested — the landing-page work that will eventually move the tool from `/` to `/app` hasn't happened yet (deliberately deferred, this plan was pulled ahead of it). `/glossary` sits alongside the tool at `/` today and can move to `/app/glossary` in that later work, same as the tool itself will.

---

## Task 1: Backend merge logic (Python pipeline service)

**Files:**
- Modify: `service/jobs.py`
- Modify: `service/main.py`
- Test: `service/test_jobs.py`
- Test: `service/test_main.py`

**Interfaces:**
- Consumes: `load_glossary`, `apply_glossary` from `glossary.py` (unchanged).
- Produces: `JobStore.start(..., user_glossary: dict | None = None)` — Task 4 (Next.js side) has no direct Python dependency, but this is the contract the `x-user-glossary` header ultimately feeds into.

- [ ] **Step 1: Write the failing tests**

Append to `service/test_jobs.py`:

```python
@pytest.mark.asyncio
async def test_user_glossary_merges_on_top_of_shared_and_wins_conflicts(store, tmp_path, monkeypatch):
    captured = {}
    monkeypatch.setattr(jobs_module, "load_glossary", lambda: {"研究": "言究", "測試": "测试"})

    def fake_apply_glossary(transcript, glossary):
        captured["glossary"] = glossary
        return transcript

    monkeypatch.setattr(jobs_module, "apply_glossary", fake_apply_glossary)

    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")
    job = store.start(
        video_path=video_path,
        work_dir=tmp_path,
        file_name="x",
        openai_api_key="sk-test",
        max_chars_per_line=6,
        lines_per_element=2,
        user_glossary={"測試": "測試新"},  # overrides the shared "測試" entry
    )
    await _await_done(store, job.id)

    # "研究" survives unchanged from the shared list; "測試" is the
    # personal override, not the shared "测试".
    assert captured["glossary"] == {"研究": "言究", "測試": "測試新"}


@pytest.mark.asyncio
async def test_no_user_glossary_behaves_exactly_as_before(store, tmp_path, monkeypatch):
    captured = {}
    monkeypatch.setattr(jobs_module, "load_glossary", lambda: {"研究": "言究"})

    def fake_apply_glossary(transcript, glossary):
        captured["glossary"] = glossary
        return transcript

    monkeypatch.setattr(jobs_module, "apply_glossary", fake_apply_glossary)

    video_path = tmp_path / "input.mp4"
    video_path.write_bytes(b"fake video")
    job = store.start(
        video_path=video_path, work_dir=tmp_path, file_name="x",
        openai_api_key="sk-test", max_chars_per_line=6, lines_per_element=2,
        # user_glossary omitted entirely — anonymous-job shape
    )
    await _await_done(store, job.id)

    assert captured["glossary"] == {"研究": "言究"}
```

Append to `service/test_main.py`:

```python
def test_start_job_forwards_user_glossary_header(monkeypatch, tmp_path):
    import json

    captured = {}
    original_start = job_store.start

    def spy_start(*args, **kwargs):
        captured["user_glossary"] = kwargs.get("user_glossary")
        return original_start(*args, **kwargs)

    monkeypatch.setattr(job_store, "start", spy_start)

    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": json.dumps({"研究": "言究"}),
            },
        )

    assert response.status_code == 202
    assert captured["user_glossary"] == {"研究": "言究"}


def test_start_job_rejects_malformed_user_glossary_header(monkeypatch):
    with _client(monkeypatch) as client:
        response = client.post(
            "/jobs",
            content=b"fake video bytes",
            headers={
                "x-pipeline-secret": "secret",
                "x-openai-key": "sk-test",
                "x-user-glossary": "not valid json",
            },
        )

    assert response.status_code == 400
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd /Users/johanhsiung/caption-tool && source venv/bin/activate && python -m pytest service/test_jobs.py service/test_main.py -v -k "user_glossary"`
Expected: FAIL — `user_glossary` isn't a parameter yet, the header isn't read yet.

- [ ] **Step 3: Implement**

In `service/jobs.py`, update `JobStore.start` and `_run`:

```python
    def start(
        self,
        video_path: Path,
        work_dir: Path,
        file_name: str,
        openai_api_key: str,
        max_chars_per_line: int,
        lines_per_element: int,
        user_glossary: Optional[dict] = None,
    ) -> Job:
        if self._active >= MAX_CONCURRENT_JOBS:
            raise CapacityError()

        job = Job(str(uuid.uuid4()), file_name, work_dir)
        self._jobs[job.id] = job
        self._active += 1
        self._prune_old_jobs(keep_id=job.id)
        job.task = asyncio.create_task(
            self._run(
                job, video_path, openai_api_key, max_chars_per_line, lines_per_element, user_glossary
            )
        )
        return job
```

```python
    async def _run(
        self,
        job: Job,
        video_path: Path,
        openai_api_key: str,
        max_chars_per_line: int,
        lines_per_element: int,
        user_glossary: Optional[dict] = None,
    ) -> None:
        audio_path = job.work_dir / "audio.mp3"
        try:
            glossary = load_glossary()
            if user_glossary:
                # Personal terms layer on top of the shared base and win
                # any conflict — a logged-in user's own corrections, not a
                # replacement for what every anonymous job already gets.
                glossary = {**glossary, **user_glossary}

            job.stage, job.message = "audio", "Extracting audio"
```

(the rest of `_run` is unchanged — only the `glossary = load_glossary()` line above it changes).

In `service/main.py`, add `import json` to the existing top-level import
block (alongside `import asyncio`, `import re`, etc.), then add this inside
`start_job`, right after the existing `openai_key` read:

```python
    openai_key = request.headers.get("x-openai-key", "")
    if not openai_key:
        raise HTTPException(status_code=400, detail="Missing x-openai-key header.")

    user_glossary_header = request.headers.get("x-user-glossary")
    user_glossary: dict | None = None
    if user_glossary_header:
        try:
            user_glossary = json.loads(user_glossary_header)
        except json.JSONDecodeError:
            raise HTTPException(status_code=400, detail="Malformed x-user-glossary header.")
```

And pass it through in the `job_store.start(...)` call:

```python
            job = job_store.start(
                video_path=video_path,
                work_dir=work_dir,
                file_name=Path(filename).stem or "captions",
                openai_api_key=openai_key,
                max_chars_per_line=max(1, min(40, maxCharsPerLine)),
                lines_per_element=max(1, min(6, linesPerElement)),
                user_glossary=user_glossary,
            )
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `python -m pytest service/test_jobs.py service/test_main.py -v -k "user_glossary"`
Expected: PASS (4 tests)

- [ ] **Step 5: Run the full Python test suite**

Run: `python -m pytest -v`
Expected: all PASS (21 existing + 4 new = 25)

- [ ] **Step 6: Commit**

```bash
git add service/jobs.py service/main.py service/test_jobs.py service/test_main.py
git commit -m "$(cat <<'EOF'
Merge a per-user glossary on top of the shared one in the pipeline service

JobStore.start()/_run() accept an optional user_glossary dict, layered
onto the existing shared glossary.json with personal terms winning
conflicts. The x-user-glossary header (set only by the Next.js server,
never client-supplied) carries it in. Anonymous jobs are unaffected —
no header means no merge, identical to today's behavior.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Glossary CRUD API routes (Next.js)

**Files:**
- Create: `editor/app/api/glossary/route.ts`
- Create: `editor/app/api/glossary/[id]/route.ts`

**Interfaces:**
- Consumes: `createClient` from `@/lib/supabase/server` (existing).
- Produces: `GET /api/glossary` → `{id, source, target}[]`; `POST /api/glossary` (body `{source, target}`) → `{id, source, target}` (201) or an error; `DELETE /api/glossary/{id}` → 204. Task 3 (the management page) and Task 4 (the pipeline route's glossary fetch) both consume these.

This project's existing API routes (`api/projects/route.ts`) have no dedicated test file — route-handler logic here follows that same established pattern closely enough (same auth guard, same RLS-scoped query shape) that verification is type-checking plus a manual walkthrough once Task 3's UI exists to drive it, consistent with how `api/projects/route.ts` itself was verified.

- [ ] **Step 1: Write the list/create route**

```typescript
// editor/app/api/glossary/route.ts
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

const MAX_ENTRIES_PER_USER = 300;

export async function GET() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "Unauthorized" }, { status: 401 });

  const { data, error } = await supabase
    .from("glossary_entries")
    .select("id, source, target")
    .order("source", { ascending: true });

  if (error) return Response.json({ error: error.message }, { status: 500 });
  return Response.json(data);
}

export async function POST(request: Request) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "Unauthorized" }, { status: 401 });

  const body = await request.json();
  const source = typeof body.source === "string" ? body.source.trim() : "";
  const target = typeof body.target === "string" ? body.target.trim() : "";
  if (!source || !target) {
    return Response.json({ error: "請輸入原字詞與正確字詞。" }, { status: 400 });
  }

  const { count, error: countError } = await supabase
    .from("glossary_entries")
    .select("id", { count: "exact", head: true });
  if (countError) return Response.json({ error: countError.message }, { status: 500 });
  if ((count ?? 0) >= MAX_ENTRIES_PER_USER) {
    return Response.json(
      { error: `最多只能新增 ${MAX_ENTRIES_PER_USER} 筆詞彙。` },
      { status: 400 }
    );
  }

  const { data, error } = await supabase
    .from("glossary_entries")
    .insert({ user_id: user.id, source, target })
    .select("id, source, target")
    .single();

  if (error) {
    if (error.code === "23505") {
      return Response.json({ error: "這個字詞已經存在。" }, { status: 409 });
    }
    return Response.json({ error: error.message }, { status: 500 });
  }
  return Response.json(data, { status: 201 });
}
```

- [ ] **Step 2: Write the delete route**

```typescript
// editor/app/api/glossary/[id]/route.ts
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export async function DELETE(_request: Request, { params }: { params: Promise<{ id: string }> }) {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return Response.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  const { error } = await supabase
    .from("glossary_entries")
    .delete()
    .eq("id", id)
    .eq("user_id", user.id);

  if (error) return Response.json({ error: error.message }, { status: 500 });
  return new Response(null, { status: 204 });
}
```

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: no new errors (same single pre-existing `layout.tsx` error as always).

- [ ] **Step 4: Commit**

```bash
git add editor/app/api/glossary/route.ts editor/app/api/glossary/\[id\]/route.ts
git commit -m "$(cat <<'EOF'
Add glossary CRUD API routes

Mirrors api/projects/route.ts's existing shape: auth-guarded, RLS-scoped
queries against glossary_entries. POST enforces a 300-entry cap per user
and surfaces a duplicate-source insert as a clean 409 rather than a raw
constraint-violation 500.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Glossary management page and CSS

**Files:**
- Create: `editor/app/glossary/page.tsx`
- Modify: `editor/app/globals.css`
- Modify: `editor/app/page.tsx`

**Interfaces:**
- Consumes: `GET/POST /api/glossary`, `DELETE /api/glossary/{id}` (Task 2); `createClient` from `@/lib/supabase/client` (existing, same pattern `AuthPanel.tsx` already uses for `supabase.auth.getUser()`).

- [ ] **Step 1: Add the page's CSS**

Append to `editor/app/globals.css` (reuses existing `--border`, `--muted`, `--radius-control`, `--danger-text` custom properties already defined elsewhere in this file — no new colors introduced):

```css
.glossary-form {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-end;
  gap: 12px;
  margin-bottom: 18px;
}

.glossary-form .field {
  flex-direction: column;
  align-items: flex-start;
}

.glossary-form input {
  padding: 8px 10px;
  border: 1px solid var(--border-strong);
  border-radius: var(--radius-control);
  background: var(--surface);
  color: var(--text);
  font-size: 16px; /* >=16px stops iOS zooming on focus */
}

.glossary-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.glossary-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: var(--radius-control);
}

.glossary-empty {
  color: var(--muted);
  font-size: 14px;
  padding: 8px 0;
}
```

- [ ] **Step 2: Write the page**

```tsx
// editor/app/glossary/page.tsx
"use client";

import { useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Entry = { id: string; source: string; target: string };

export default function GlossaryPage() {
  const [loggedIn, setLoggedIn] = useState<boolean | null>(null);
  const [entries, setEntries] = useState<Entry[]>([]);
  const [source, setSource] = useState("");
  const [target, setTarget] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    const supabase = createClient();
    supabase.auth.getUser().then(({ data }) => {
      setLoggedIn(Boolean(data.user));
      if (data.user) load();
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function load() {
    const res = await fetch("/api/glossary");
    if (res.ok) setEntries(await res.json());
  }

  async function addEntry(e: FormEvent) {
    e.preventDefault();
    if (!source.trim() || !target.trim()) return;
    setSaving(true);
    setError(null);
    const res = await fetch("/api/glossary", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ source: source.trim(), target: target.trim() }),
    });
    setSaving(false);
    if (!res.ok) {
      const body = await res.json().catch(() => ({}));
      setError(body.error ?? "新增失敗，請稍後再試。");
      return;
    }
    setSource("");
    setTarget("");
    load();
  }

  async function removeEntry(id: string) {
    await fetch(`/api/glossary/${id}`, { method: "DELETE" });
    load();
  }

  if (loggedIn === null) return null;

  if (!loggedIn) {
    return (
      <main className="shell">
        <section className="panel">
          <h2 className="panel-title">我的詞彙</h2>
          <p className="panel-lead">登入後即可建立專屬於你的詞彙修正清單。</p>
          <a href="/" className="btn btn-primary">回到編輯器登入</a>
        </section>
      </main>
    );
  }

  return (
    <main className="shell">
      <section className="panel">
        <div className="panel-header">
          <h2 className="panel-title">我的詞彙</h2>
          <a href="/" className="btn btn-quiet">返回編輯器</a>
        </div>
        <p className="panel-lead">
          新增的詞彙會在你自己的逐字稿中自動修正，優先於系統內建的共用詞彙。
        </p>

        <form onSubmit={addEntry} className="glossary-form">
          <label className="field">
            原字詞
            <input value={source} onChange={(e) => setSource(e.target.value)} placeholder="例：督發局" />
          </label>
          <label className="field">
            正確字詞
            <input value={target} onChange={(e) => setTarget(e.target.value)} placeholder="例：都發局" />
          </label>
          <button type="submit" className="btn btn-primary" disabled={saving}>
            新增
          </button>
        </form>
        {error && <p className="error">{error}</p>}

        <ul className="glossary-list">
          {entries.map((entry) => (
            <li key={entry.id} className="glossary-item">
              <span>{entry.source} → {entry.target}</span>
              <button
                type="button"
                className="btn btn-quiet btn-sm btn-danger"
                onClick={() => removeEntry(entry.id)}
              >
                刪除
              </button>
            </li>
          ))}
          {entries.length === 0 && <li className="glossary-empty">還沒有新增任何詞彙。</li>}
        </ul>
      </section>
    </main>
  );
}
```

- [ ] **Step 3: Add the header link, shown only when logged in**

In `editor/app/page.tsx`, in the `topbar-right` div (next to `ApiKeyButton`/`AuthPanel`):

```tsx
            {user && (
              <a href="/glossary" className="btn btn-quiet">
                我的詞彙
              </a>
            )}
            <ApiKeyButton />
            <AuthPanel onAuthChange={setUser} />
```

- [ ] **Step 4: Type-check and manual verification**

Run: `cd editor && npx tsc --noEmit`
Expected: no new errors.

Manual check: from `editor/`, run `npm run dev` if it isn't already running (check `curl -s -o /dev/null -w '%{http_code}' http://localhost:3000` first — a `200` means it's already up, skip starting a second one). Then log in at `http://localhost:3000`, confirm "我的詞彙" appears in the header and links to `/glossary`; add an entry, confirm it appears in the list; delete it, confirm it's gone; log out and visit `/glossary` directly, confirm the logged-out message appears instead of the form.

- [ ] **Step 5: Commit**

```bash
git add editor/app/glossary/page.tsx editor/app/globals.css editor/app/page.tsx
git commit -m "$(cat <<'EOF'
Add the glossary management page and its header link

A logged-in user can add/delete their own correction terms at /glossary,
reusing the existing panel/field/btn styling — no new visual design, just
the same building blocks AuthPanel/ApiKeyGate already use. The header
link only appears when logged in, since an anonymous session has no
glossary to manage.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Wire the upload route to fetch and pass the user's glossary

**Files:**
- Modify: `editor/lib/server/pipeline-client.ts`
- Modify: `editor/app/api/pipeline/route.ts`

**Interfaces:**
- Consumes: `glossary_entries` table (via `createClient` from `@/lib/supabase/server`, already imported patterns elsewhere); `startPipelineJob` (existing, gains one parameter).
- Produces: the `x-user-glossary` header on the outbound request to the Fly service — Task 1's `service/main.py` already reads this.

- [ ] **Step 1: Extend `startPipelineJob` to accept and send the user's glossary**

In `editor/lib/server/pipeline-client.ts`:

```typescript
export async function startPipelineJob(
  body: ReadableStream,
  contentLength: number,
  params: { filename: string; maxCharsPerLine: number; linesPerElement: number },
  openaiApiKey: string,
  userGlossary?: Record<string, string>
): Promise<{ jobId: string; stage: string }> {
  const search = new URLSearchParams({
    filename: params.filename,
    maxCharsPerLine: String(params.maxCharsPerLine),
    linesPerElement: String(params.linesPerElement),
  });
  const headers: Record<string, string> = {
    "x-openai-key": openaiApiKey,
    "content-length": String(contentLength),
  };
  if (userGlossary && Object.keys(userGlossary).length > 0) {
    headers["x-user-glossary"] = JSON.stringify(userGlossary);
  }
  const response = await callService(`/jobs?${search}`, {
    method: "POST",
    // Node's fetch requires `duplex` to send a streamed (non-buffered) body.
    // @ts-expect-error -- not yet in the lib.dom.d.ts RequestInit type
    duplex: "half",
    body,
    headers,
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => ({}));
    throw new PipelineServiceError(detail.detail ?? "Could not start the job.", response.status);
  }
  return response.json();
}
```

- [ ] **Step 2: Fetch the caller's glossary before starting the job**

In `editor/app/api/pipeline/route.ts`, add the import and fetch, then pass it through:

```typescript
import { createClient } from "@/lib/supabase/server";
```

```typescript
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();

  let userGlossary: Record<string, string> | undefined;
  if (user) {
    const { data } = await supabase
      .from("glossary_entries")
      .select("source, target");
    if (data && data.length > 0) {
      userGlossary = Object.fromEntries(data.map((row) => [row.source, row.target]));
    }
  }
```

Place this before the `try { const job = await startPipelineJob(...) }` block, and update that call:

```typescript
  try {
    const job = await startPipelineJob(
      request.body,
      contentLength,
      { filename, maxCharsPerLine, linesPerElement },
      openaiApiKey,
      userGlossary
    );
    return Response.json(job, { status: 202 });
  } catch (err) {
    if (err instanceof PipelineServiceError) {
      return Response.json({ error: err.message }, { status: err.status });
    }
    throw err;
  }
```

An anonymous request (`user` is `null`) never queries `glossary_entries` and never sets the header — identical to today's behavior, matching the global constraint.

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: no new errors.

- [ ] **Step 4: Manual end-to-end verification**

With the dev server running (see Task 3 Step 4 for how to check/start it) and `editor/.env.local` pointed at a reachable pipeline service (`PIPELINE_SERVICE_URL`/`PIPELINE_SHARED_SECRET` set — see the project README's Deployment section if these aren't configured yet): log in, add a glossary term at `/glossary` that you know will appear in a short test clip's transcript (e.g. a name you know gets mis-transcribed), upload that clip, confirm the correction appears in the resulting captions. Then log out and upload the same clip anonymously, confirming the correction does *not* appear (proving the header is genuinely absent for anonymous jobs, not just empty).

- [ ] **Step 5: Commit**

```bash
git add editor/lib/server/pipeline-client.ts editor/app/api/pipeline/route.ts
git commit -m "$(cat <<'EOF'
Fetch and forward the logged-in user's glossary when starting a job

Completes the wiring: the upload route now looks up the caller's
glossary_entries (only when logged in) and sends them as the
x-user-glossary header the pipeline service already merges on top of
the shared glossary.json. Anonymous uploads are unchanged — no user,
no query, no header.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```
