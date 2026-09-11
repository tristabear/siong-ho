# 上好 Landing Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a 上好 landing page at `/`, move the tool to `/app`, and restructure first-time onboarding into explicit sequential steps (login prompt with real benefits, then the existing API-key panel) instead of today's quiet inline button/gate.

**Architecture:** A new small `useSupabaseAuth()` hook becomes the single source of truth for session state and sign-in actions, replacing `AuthPanel`'s internal session tracking so the top-level page can gate on `user` before `AuthPanel` itself ever renders. A new `LoginPromptStep` component (full-screen, not a modal) sits in front of the existing tool, shown once per anonymous browser. The landing page itself is a static Server Component with no new data flow — pure content plus one link to `/app`.

**Tech Stack:** Next.js App Router (existing), Supabase Auth (existing `@supabase/ssr`/`@supabase/supabase-js`), no new dependencies.

**Spec:** [docs/superpowers/specs/2026-09-11-siong-ho-landing-page-design.md](../specs/2026-09-11-siong-ho-landing-page-design.md)

## Global Constraints

- Anonymous use must stay fully functional and not be pushed as a lesser option — the login prompt presents both paths with equal weight, per the spec.
- The anonymous-mode copy must not claim processing stays on-device (it doesn't — video/audio goes to the pipeline service either way). Approved wording: 「不登入也能用，我們不會儲存任何帳號資料或完成的字幕專案，完成後直接匯出即可。」
- The login-prompt step must not reappear for a returning anonymous visitor who already dismissed it (tracked in `localStorage`).
- `AuthPanel`'s existing modal behavior (compact popup, triggered by the quiet "登入"/logged-in-email button) must be preserved exactly after the `useSupabaseAuth()` refactor — this plan changes *how* it gets its data, not what it looks like or does.
- Reuse existing CSS tokens/classes (`panel`, `btn`, `btn-primary`, `btn-quiet`, `btn-google`, `field`, `auth-*`) wherever the content matches an existing pattern — per the spec, no new visual design system.
- Traditional Chinese, Taiwan usage throughout (DECISIONS.md #1). Landing page copy is fixed by the spec — use it verbatim.

---

## Task 1: `useSupabaseAuth` hook and `AuthPanel` refactor

**Files:**
- Create: `editor/lib/supabase/useSupabaseAuth.ts`
- Modify: `editor/components/AuthPanel.tsx` (full rewrite — see below)

**Interfaces:**
- Produces: `useSupabaseAuth(): { user: User | null | undefined; signInWithGoogle(next?: string): Promise<void>; sendMagicLink(email: string, next?: string): Promise<string | null>; signOut(): Promise<void> }` — `user` is `undefined` while the initial session check is in flight, `null` once confirmed logged out. `sendMagicLink` returns an error message string on failure, `null` on success. Tasks 2 and 3 both consume this hook.
- Produces: `AuthPanel`'s new prop shape: `{ user: User | null | undefined; signInWithGoogle: SupabaseAuth["signInWithGoogle"]; sendMagicLink: SupabaseAuth["sendMagicLink"]; signOut: SupabaseAuth["signOut"] }` — Task 3's call site must be updated to match (it currently passes `onAuthChange={setUser}`, which no longer exists).

This task has no automated test suite — verification is type-checking plus a manual check that `AuthPanel`'s visible behavior is unchanged (this codebase has no existing test coverage for auth-flow components; `AuthPanel`/`ApiKeyGate` have none today either).

- [ ] **Step 1: Write the hook**

```typescript
// editor/lib/supabase/useSupabaseAuth.ts
"use client";

import { useEffect, useMemo, useState } from "react";
import type { User } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/client";

export type SupabaseAuth = {
  /** undefined while the initial session check is in flight, null once confirmed logged out. */
  user: User | null | undefined;
  signInWithGoogle(next?: string): Promise<void>;
  /** Returns an error message on failure, null on success. */
  sendMagicLink(email: string, next?: string): Promise<string | null>;
  signOut(): Promise<void>;
};

export function useSupabaseAuth(): SupabaseAuth {
  const [user, setUser] = useState<User | null | undefined>(undefined);
  const supabase = useMemo(() => createClient(), []);

  useEffect(() => {
    supabase.auth.getUser().then(({ data }) => setUser(data.user));

    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      setUser(session?.user ?? null);
    });

    return () => listener.subscription.unsubscribe();
  }, [supabase]);

  async function signInWithGoogle(next: string = "/") {
    await supabase.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo: `${location.origin}/auth/callback?next=${encodeURIComponent(next)}` },
    });
  }

  async function sendMagicLink(email: string, next: string = "/"): Promise<string | null> {
    const { error } = await supabase.auth.signInWithOtp({
      email,
      options: { emailRedirectTo: `${location.origin}/auth/callback?next=${encodeURIComponent(next)}` },
    });
    return error ? error.message : null;
  }

  async function signOut() {
    await supabase.auth.signOut();
  }

  return { user, signInWithGoogle, sendMagicLink, signOut };
}
```

- [ ] **Step 2: Rewrite `AuthPanel.tsx` to consume the hook via props**

```tsx
// editor/components/AuthPanel.tsx
"use client";

import { useState } from "react";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";
import ModalPortal from "@/components/ModalPortal";

type Props = Pick<SupabaseAuth, "user" | "signInWithGoogle" | "sendMagicLink" | "signOut">;

export default function AuthPanel({ user, signInWithGoogle, sendMagicLink, signOut }: Props) {
  const [showLogin, setShowLogin] = useState(false);
  const [email, setEmail] = useState("");
  const [sent, setSent] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSendMagicLink() {
    if (!email.trim()) return;
    setLoading(true);
    setError(null);
    const errorMessage = await sendMagicLink(email.trim(), "/app");
    setLoading(false);
    if (errorMessage) {
      setError(errorMessage);
    } else {
      setSent(true);
    }
  }

  if (user) {
    return (
      <div className="auth-user">
        <span className="auth-email">{user.email}</span>
        <button type="button" className="btn btn-quiet" onClick={signOut}>
          登出
        </button>
      </div>
    );
  }

  if (!showLogin) {
    return (
      <button type="button" className="btn btn-quiet" onClick={() => setShowLogin(true)}>
        登入
      </button>
    );
  }

  return (
    <ModalPortal>
      <div className="auth-modal-backdrop" onClick={() => setShowLogin(false)}>
        <div className="auth-modal" onClick={(e) => e.stopPropagation()}>
          <h2 className="auth-title">登入</h2>
          <p className="auth-lead">登入後可跨裝置儲存專案與詞彙表。</p>

          {!sent ? (
            <>
              <button type="button" className="btn btn-google" onClick={() => signInWithGoogle("/app")}>
                使用 Google 帳號登入
              </button>

              <div className="auth-divider"><span>或</span></div>

              <label className="field">
                電子郵件（發送一次性連結）
                <input
                  type="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  onKeyDown={(e) => e.key === "Enter" && handleSendMagicLink()}
                  placeholder="you@example.com"
                  autoFocus
                />
              </label>
              {error && <p className="auth-error">{error}</p>}
              <div className="auth-actions">
                <button type="button" className="btn btn-quiet" onClick={() => setShowLogin(false)}>
                  取消
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={handleSendMagicLink}
                  disabled={loading || !email.trim()}
                >
                  {loading ? "傳送中…" : "傳送連結"}
                </button>
              </div>
            </>
          ) : (
            <div className="auth-sent">
              <p>已寄出！請查看 <strong>{email}</strong> 的收件匣，點擊連結即可登入。</p>
              <button type="button" className="btn" onClick={() => { setSent(false); setShowLogin(false); }}>
                關閉
              </button>
            </div>
          )}
        </div>
      </div>
    </ModalPortal>
  );
}
```

Note this is a straight behavioral port: every branch, every class name, every piece of copy is unchanged from the current file — only where `user`/`signInWithGoogle`/`sendMagicLink`/`signOut` come from has changed (props instead of an internally-owned Supabase client and `onAuthChange` callback), and the magic-link redirect now explicitly targets `/app` instead of the bare default.

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: errors in `editor/app/page.tsx` (still passing the old `onAuthChange` prop, which no longer exists) — this is the expected, correct intermediate state; Task 3 fixes it. Confirm there are no OTHER new errors beyond that one call site.

- [ ] **Step 4: Commit**

```bash
cd /Users/johanhsiung/caption-tool
git add editor/lib/supabase/useSupabaseAuth.ts editor/components/AuthPanel.tsx
git commit -m "$(cat <<'EOF'
Extract useSupabaseAuth hook, refactor AuthPanel to consume it via props

Lifts session tracking out of AuthPanel so a parent page can know `user`
before AuthPanel itself renders — needed for the upcoming login-prompt
onboarding step, which has to make that decision first. AuthPanel's own
visible behavior (the compact modal, every button/copy) is unchanged;
only where its data comes from changed. Magic-link redirects now target
/app explicitly instead of the bare default.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: `LoginPromptStep` component

**Files:**
- Create: `editor/components/LoginPromptStep.tsx`
- Modify: `editor/app/globals.css` (append onboarding-specific classes)

**Interfaces:**
- Consumes: `SupabaseAuth`'s `signInWithGoogle`/`sendMagicLink` (Task 1).
- Produces: `LoginPromptStep({ onSkip, signInWithGoogle, sendMagicLink }: { onSkip(): void; signInWithGoogle: SupabaseAuth["signInWithGoogle"]; sendMagicLink: SupabaseAuth["sendMagicLink"] })` — Task 3 renders this and supplies `onSkip`.

- [ ] **Step 1: Add the CSS**

Append to `editor/app/globals.css`:

```css
.onboarding-step {
  max-width: 480px;
  margin: 40px auto;
}

.onboarding-choices {
  display: flex;
  flex-direction: column;
  gap: 20px;
}

.onboarding-choice {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.onboarding-choice h3 {
  font-size: 15px;
  margin: 0;
}

.onboarding-benefits {
  margin: 0;
  padding-left: 20px;
  color: var(--muted);
  font-size: 13px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.onboarding-divider {
  display: flex;
  align-items: center;
  gap: 8px;
  color: var(--faint);
  font-size: 12px;
}

.onboarding-divider::before,
.onboarding-divider::after {
  content: "";
  flex: 1;
  height: 1px;
  background: var(--border);
}
```

- [ ] **Step 2: Write the component**

```tsx
// editor/components/LoginPromptStep.tsx
"use client";

import { useState } from "react";
import type { SupabaseAuth } from "@/lib/supabase/useSupabaseAuth";

type Props = {
  onSkip(): void;
  signInWithGoogle: SupabaseAuth["signInWithGoogle"];
  sendMagicLink: SupabaseAuth["sendMagicLink"];
};

export default function LoginPromptStep({ onSkip, signInWithGoogle, sendMagicLink }: Props) {
  const [email, setEmail] = useState("");
  const [sent, setSent] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSendMagicLink() {
    if (!email.trim()) return;
    setLoading(true);
    setError(null);
    const errorMessage = await sendMagicLink(email.trim(), "/app");
    setLoading(false);
    if (errorMessage) {
      setError(errorMessage);
    } else {
      setSent(true);
    }
  }

  return (
    <main className="shell">
      <section className="panel onboarding-step">
        <h2 className="panel-title">要登入嗎？</h2>

        {sent ? (
          <div className="auth-sent">
            <p>已寄出！請查看 <strong>{email}</strong> 的收件匣，點擊連結即可登入。</p>
          </div>
        ) : (
          <div className="onboarding-choices">
            <div className="onboarding-choice">
              <h3>登入</h3>
              <ul className="onboarding-benefits">
                <li>跨裝置查看已儲存的專案</li>
                <li>建立專屬於你的詞彙修正清單</li>
              </ul>
              <button type="button" className="btn btn-google" onClick={() => signInWithGoogle("/app")}>
                使用 Google 帳號登入
              </button>
              <div className="auth-divider"><span>或</span></div>
              <label className="field">
                電子郵件（發送一次性連結）
                <input
                  type="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  onKeyDown={(e) => e.key === "Enter" && handleSendMagicLink()}
                  placeholder="you@example.com"
                />
              </label>
              {error && <p className="auth-error">{error}</p>}
              <button
                type="button"
                className="btn btn-primary"
                onClick={handleSendMagicLink}
                disabled={loading || !email.trim()}
              >
                {loading ? "傳送中…" : "傳送連結"}
              </button>
            </div>

            <div className="onboarding-divider"><span>或</span></div>

            <div className="onboarding-choice">
              <h3>不登入，直接使用</h3>
              <p className="panel-lead">
                不登入也能用，我們不會儲存任何帳號資料或完成的字幕專案，完成後直接匯出即可。
              </p>
              <button type="button" className="btn" onClick={onSkip}>
                略過，直接開始
              </button>
            </div>
          </div>
        )}
      </section>
    </main>
  );
}
```

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: same single pre-existing intermediate state as Task 1 (the `app/page.tsx` `onAuthChange` mismatch) — no new errors from this task's own files.

- [ ] **Step 4: Commit**

```bash
cd /Users/johanhsiung/caption-tool
git add editor/components/LoginPromptStep.tsx editor/app/globals.css
git commit -m "$(cat <<'EOF'
Add LoginPromptStep, the full-screen first-time onboarding step

Presents logging in and staying anonymous with equal visual weight, per
the design spec — this is deliberately not a login wall with a small
skip link. The anonymous-mode copy is accurate about what actually
happens (nothing saved server-side without an account) rather than
claiming processing stays on-device, which it doesn't.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Move the tool to `/app` and wire the onboarding gate

**Files:**
- Modify: `editor/app/page.tsx` → moved to `editor/app/app/page.tsx` (git mv, then edited)

**Interfaces:**
- Consumes: `useSupabaseAuth` (Task 1), `LoginPromptStep` (Task 2), `AuthPanel`'s new prop shape (Task 1).
- Produces: the tool now lives at `/app` — Task 4's landing page links here.

- [ ] **Step 1: Move the file**

```bash
cd /Users/johanhsiung/caption-tool/editor
mkdir -p app/app
git mv app/page.tsx app/app/page.tsx
```

- [ ] **Step 2: Update imports and top-of-component state**

In `editor/app/app/page.tsx`, replace this import block:

```tsx
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { User } from "@supabase/supabase-js";
import BlockCard from "@/components/BlockCard";
import UploadPanel from "@/components/UploadPanel";
import AuthPanel from "@/components/AuthPanel";
import ApiKeyGate, { ApiKeyButton } from "@/components/ApiKeyGate";
```

with:

```tsx
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import BlockCard from "@/components/BlockCard";
import UploadPanel from "@/components/UploadPanel";
import AuthPanel from "@/components/AuthPanel";
import ApiKeyGate, { ApiKeyButton } from "@/components/ApiKeyGate";
import LoginPromptStep from "@/components/LoginPromptStep";
import { useSupabaseAuth } from "@/lib/supabase/useSupabaseAuth";
```

(the rest of the import block — `@/lib/document`, `@/lib/tokens`, `@/lib/timing` — is unchanged; `User` is no longer imported directly since `Page` no longer declares its own `useState<User | null>`).

Then replace:

```tsx
  // Auth + project persistence
  const [user, setUser] = useState<User | null>(null);
  const [projectId, setProjectId] = useState<string | null>(null);
```

with:

```tsx
  // Auth + project persistence
  const { user, signInWithGoogle, sendMagicLink, signOut } = useSupabaseAuth();
  const [projectId, setProjectId] = useState<string | null>(null);

  // Shown once per anonymous browser, then remembered.
  const LOGIN_PROMPT_KEY = "caption-tool/login-prompt-dismissed@1";
  const [loginPromptDismissed, setLoginPromptDismissed] = useState<boolean | null>(null);

  useEffect(() => {
    try {
      setLoginPromptDismissed(localStorage.getItem(LOGIN_PROMPT_KEY) === "1");
    } catch {
      setLoginPromptDismissed(true); // private mode / storage unavailable — don't block the tool over this
    }
  }, []);

  function dismissLoginPrompt() {
    try {
      localStorage.setItem(LOGIN_PROMPT_KEY, "1");
    } catch {
      /* quota or private mode — the in-memory state below still works for this session */
    }
    setLoginPromptDismissed(true);
  }
```

- [ ] **Step 3: Gate the render**

Find the existing:

```tsx
  return (
    <>
      <div className="topbar">
```

Replace with:

```tsx
  // Still resolving session/dismissal state — avoid flashing the wrong screen.
  if (user === undefined || loginPromptDismissed === null) return null;

  if (!user && !loginPromptDismissed) {
    return (
      <LoginPromptStep
        onSkip={dismissLoginPrompt}
        signInWithGoogle={signInWithGoogle}
        sendMagicLink={sendMagicLink}
      />
    );
  }

  return (
    <>
      <div className="topbar">
```

- [ ] **Step 4: Update the `AuthPanel` call site**

Find:

```tsx
            <ApiKeyButton />
            <AuthPanel onAuthChange={setUser} />
```

Replace with:

```tsx
            <ApiKeyButton />
            <AuthPanel user={user} signInWithGoogle={signInWithGoogle} sendMagicLink={sendMagicLink} signOut={signOut} />
```

- [ ] **Step 5: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: clean (the intermediate `onAuthChange` mismatch from Tasks 1-2 is now resolved).

- [ ] **Step 6: Manual verification**

Start the dev server if it isn't already running (`curl -s -o /dev/null -w '%{http_code}' http://localhost:3000` — a `200` means one's already up). Then:
- Clear this browser's `localStorage` for the dev origin (or use a private window) and visit `http://localhost:3000/app` directly — confirm the login prompt appears, both paths (Google/email vs. skip) are visually equal-weight, and skipping takes you into the tool.
- Reload `/app` — confirm the login prompt does *not* reappear (dismissal was remembered).
- Log in via the still-existing compact `AuthPanel` modal from inside the tool (the "登入" button in the topbar) and confirm it still opens/behaves exactly as before.

- [ ] **Step 7: Commit**

```bash
cd /Users/johanhsiung/caption-tool
git add editor/app/page.tsx editor/app/app/page.tsx
git commit -m "$(cat <<'EOF'
Move the tool to /app and wire the login-prompt onboarding gate

The tool's own logic is otherwise completely unchanged — this only adds
the session/dismissal-state gate in front of the existing render tree,
using Task 1's hook and Task 2's new step component. The landing page
that will take over the vacated / path is the next task.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

(Git will show this as a rename with modifications — `app/page.tsx` → `app/app/page.tsx` — since the diff is concentrated in a handful of hunks against an otherwise-unchanged 495-line file.)

---

## Task 4: The 上好 landing page

**Files:**
- Create: `editor/app/page.tsx` (new content, at the path Task 3 vacated)
- Modify: `editor/app/globals.css` (append landing-page-specific classes)

**Interfaces:** none — static content, no new logic. Links to `/app` (Task 3).

- [ ] **Step 1: Add the CSS**

Append to `editor/app/globals.css`:

```css
.landing {
  max-width: 640px;
  margin: 0 auto;
  padding: 48px 16px calc(48px + env(safe-area-inset-bottom));
}

.landing-hero {
  text-align: center;
  margin-bottom: 40px;
}

.landing-hero h1 {
  font-family: var(--font-serif);
  font-size: 34px;
  letter-spacing: -0.02em;
  margin: 0 0 12px;
}

.landing-pitch {
  color: var(--muted);
  font-size: 15px;
  line-height: 1.6;
  margin: 0 0 28px;
}

.landing-section {
  margin-bottom: 28px;
}

.landing-section h2 {
  font-size: 17px;
  margin: 0 0 8px;
}

.landing-section p {
  color: var(--muted);
  font-size: 14px;
  line-height: 1.7;
  margin: 0;
}

.landing-cta {
  text-align: center;
  margin-top: 40px;
}
```

- [ ] **Step 2: Write the landing page**

```tsx
// editor/app/page.tsx
export default function LandingPage() {
  return (
    <main className="landing">
      <section className="landing-hero">
        <h1>上好</h1>
        <p className="landing-pitch">
          台灣華語 siōng hó 的字幕工具，幫你上好字幕，精準逐字配對時間軸。
        </p>
        <a href="/app" className="btn btn-primary">開始使用</a>
      </section>

      <section className="landing-section">
        <h2>怎麼運作</h2>
        <p>
          上傳影片 → 生成逐字稿 → 手機編輯校對、分段換行 → 匯出標準 SRT
          字幕檔，可直接匯入 VLLO、Suila 等手機影片剪輯 app。
        </p>
      </section>

      <section className="landing-section">
        <h2>辨識與校正</h2>
        <p>
          OpenAI 的 GPT Transcribe 負責語音轉文字，並特別針對台灣用語校正；
          斷詞則交由中研院（Academia Sinica）CKIP 系統校正。
        </p>
      </section>

      <section className="landing-section">
        <h2>編輯預設</h2>
        <p>
          每行預設最多 6 個字，避免字幕一次塞太多字，這個數字可以隨時調整。
        </p>
      </section>

      <section className="landing-section">
        <h2>費用</h2>
        <p>
          託管由製作者免費提供；OpenAI 的辨識費用由使用者自行負擔（自備金鑰），
          以實際計費為準 —— 一小時的影片，辨識費用還不到一杯咖啡的錢。
        </p>
      </section>

      <div className="landing-cta">
        <a href="/app" className="btn btn-primary">開始使用</a>
      </div>
    </main>
  );
}
```

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: clean.

- [ ] **Step 4: Manual verification**

With the dev server running, visit `http://localhost:3000/` — confirm the landing page renders (not the tool), both "開始使用" buttons link to `/app`, and clicking through lands you in the onboarding flow from Task 3.

- [ ] **Step 5: Commit**

```bash
cd /Users/johanhsiung/caption-tool
git add editor/app/page.tsx editor/app/globals.css
git commit -m "$(cat <<'EOF'
Add the 上好 landing page at /

Static content, no new data flow. Copy matches the design spec exactly,
including the accuracy corrections agreed during design (the model's
actual role vs. what it claims to be trained on, real OpenAI pricing
instead of a currency-converted estimate).

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: "How do I get an API key?" disclosure

**Files:**
- Modify: `editor/components/ApiKeyGate.tsx`
- Modify: `editor/app/globals.css` (append disclosure styling)

**Interfaces:** none — self-contained addition to the existing "no key" panel.

- [ ] **Step 1: Add the CSS**

Append to `editor/app/globals.css`:

```css
.key-help {
  margin-top: 4px;
}

.key-help summary {
  cursor: pointer;
  font-size: 13px;
  color: var(--muted);
}

.key-help ol {
  margin: 10px 0 0;
  padding-left: 20px;
  font-size: 13px;
  color: var(--muted);
  line-height: 1.8;
}
```

- [ ] **Step 2: Add the disclosure to the "no key" panel**

In `editor/components/ApiKeyGate.tsx`, find the panel's closing structure:

```tsx
        <label className="field">
          API 金鑰
          <input
            type="password"
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && save()}
            placeholder="sk-proj-…"
            autoFocus
          />
        </label>
        <div className="auth-actions">
          <button
            type="button"
            className="btn btn-primary"
            onClick={save}
            disabled={!draft.trim().startsWith("sk-")}
          >
            儲存並繼續
          </button>
        </div>
      </section>
    );
  }
```

Insert the disclosure between the `<label>` block and the `<div className="auth-actions">` block:

```tsx
        <label className="field">
          API 金鑰
          <input
            type="password"
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && save()}
            placeholder="sk-proj-…"
            autoFocus
          />
        </label>

        <details className="key-help">
          <summary>怎麼取得金鑰？</summary>
          <ol>
            <li>前往 platform.openai.com，註冊或登入帳號。</li>
            <li>在「Billing」加入付款方式（OpenAI 的 API 是用量計費，需要先設定才能建立金鑰）。</li>
            <li>回到「API keys」頁面，點擊「Create new secret key」。</li>
            <li>複製產生的金鑰（以 sk- 開頭），貼到上方欄位。</li>
          </ol>
        </details>

        <div className="auth-actions">
          <button
            type="button"
            className="btn btn-primary"
            onClick={save}
            disabled={!draft.trim().startsWith("sk-")}
          >
            儲存並繼續
          </button>
        </div>
      </section>
    );
  }
```

- [ ] **Step 3: Type-check**

Run: `cd editor && npx tsc --noEmit`
Expected: clean.

- [ ] **Step 4: Manual verification**

With the dev server running and no API key set (clear `localStorage` or use a private window), reach the API-key panel (via `/app`, skipping login) and confirm "怎麼取得金鑰？" is collapsed by default and expands to the numbered steps on click, without disturbing the rest of the panel's layout.

- [ ] **Step 5: Commit**

```bash
cd /Users/johanhsiung/caption-tool
git add editor/components/ApiKeyGate.tsx editor/app/globals.css
git commit -m "$(cat <<'EOF'
Add a collapsed "how do I get an API key" walkthrough to the key panel

Collapsed by default so it doesn't clutter the simple default view, one
click away for a visitor who's never dealt with OpenAI's billing-then-
key-creation flow before — the billing step in particular is easy to
miss.

Co-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>
EOF
)"
```
