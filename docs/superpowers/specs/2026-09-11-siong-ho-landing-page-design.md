# 上好 (Siōng-hó) Landing Page — Design

## Context

The tool currently has no landing page — the root route (`/`) is the tool
itself (upload, auth, API-key setup all rendered inline). There's nothing
that explains what the tool does, who made it, what it costs, or what
"bring your own key" means before a first-time visitor is dropped
straight into the upload screen. This spec adds a landing page under the
name **上好 (Siōng-hó)**, and restructures first-time onboarding into
explicit sequential steps rather than the current quiet inline
button/gate pattern.

This work was deliberately sequenced after the per-user glossary feature
(see [2026-09-11-per-user-glossary-design.md](2026-09-11-per-user-glossary-design.md))
specifically so the landing page's login-benefits copy — "see your own
glossary" — is true when it ships, not aspirational.

## Routing

- `editor/app/page.tsx` (currently the whole tool) moves to
  `editor/app/app/page.tsx`, serving at `/app`.
- A new `editor/app/page.tsx` becomes the landing page — a static Server
  Component, no client-side auth/key logic.
- `AuthPanel.tsx`'s login/signup redirect targets change from
  `/auth/callback` to `/auth/callback?next=/app` (the callback route
  already supports the `next` param, just isn't given one today), so a
  user who logs in lands back in the tool, not on the landing page.
- The landing page's primary call-to-action ("開始使用") links to `/app`.

## Onboarding sequence

Today, `AuthPanel` is a quiet, easy-to-miss button and `ApiKeyGate` is a
hard blocking gate — both rendered inline in the same page, with no
deliberate sequencing. This becomes three explicit steps the first time
someone without a session reaches `/app`:

1. **Login prompt** (new, full-screen — not the existing compact modal).
   Shown only when there is no active session AND the visitor hasn't
   already dismissed it (recorded in `localStorage`, so a returning
   anonymous visitor who chose to skip isn't asked again — decided
   earlier in this design). Presents both paths with **equal visual
   weight** — this is deliberately not a login wall with a small "skip"
   afterthought:
   - **Log in** — lists real, verified benefits: saved projects, and now
     genuinely "your own glossary," since that feature is built and
     working.
   - **Continue without an account** — copy must be accurate about what
     actually happens, not imply everything stays on-device: video/audio
     is uploaded to the pipeline service for processing either way (that
     part is unrelated to login). What's actually different without an
     account is that nothing is saved server-side. Approved framing:
     「不登入也能用，我們不會儲存任何帳號資料或完成的字幕專案，完成後直接匯出即可。」
     — no account, nothing persisted server-side, silent about
     on-device-vs-not since that claim would be false.
2. **API key step** — mostly already built. `ApiKeyGate.tsx`'s existing
   "no key" panel already explains, in plain language, that the key lives
   only in this device's browser and is not tied to the account
   ("金鑰只儲存在這台裝置的瀏覽器中，不會上傳到伺服器"). It just now runs *after*
   the login step in sequence, rather than being the first and only gate.
   **New addition:** a progressive-disclosure "怎麼取得金鑰？" link/disclosure
   in the same panel (collapsed by default, so it doesn't clutter the
   simple default view) — a short numbered walkthrough for visitors who've
   never set up billing on an OpenAI account before: create/log into an
   OpenAI account → add a payment method under Billing → API keys → create
   new key → copy it in here. This is genuinely non-obvious for a
   non-technical visitor (the billing step in particular trips people up),
   and a one-click-away disclosure keeps it out of the way for anyone who
   already knows the process.
3. **The tool.**

**Shared auth logic:** `AuthPanel`'s modal (kept — still useful for
logging in later, from inside the tool, after having skipped) and the new
full-screen login-prompt step both need the same `signInWithGoogle`/
`sendMagicLink` logic. Rather than duplicate it, both pull from a new
small hook, `useSupabaseAuth()`, returning the two action functions plus
`loading`/`error` state — keeping the two presentations (compact modal vs.
full-screen step) from drifting apart on the underlying auth calls.

## Content (Traditional Chinese, Taiwan usage per DECISIONS.md #1)

1. **Hero** — 上好 as the name, one-line pitch (final wording, given by the
   user during design):
   「台灣華語 siōng hó 的字幕工具，幫你上好字幕，精準逐字配對時間軸」
2. **How it works** — final wording, given by the user during design:
   「上傳影片 → 生成逐字稿 → 手機編輯校對、分段換行 → 匯出標準 SRT 字幕檔，可直接
   匯入 VLLO、Suila 等手機影片剪輯 app」
3. **Accuracy** — corrected framing, agreed earlier in this design after
   the original phrasing overstated what the model was trained on:
   "OpenAI 的 GPT Transcribe 負責語音轉文字，並特別針對台灣用語校正；斷詞則交由
   中研院（Academia Sinica）CKIP 系統校正" — the model does speech-to-text,
   biased toward Taiwan usage via prompting; segmentation is checked
   against Academia Sinica's own Taiwan-Chinese toolkit. Does not claim
   the transcription model itself was "trained on Taiwanese Mandarin,"
   which isn't accurate.
4. **Editing defaults** — mentions the default max-characters-per-line
   setting (6, adjustable) so visitors know captions are pre-broken
   sensibly, not dumped as a wall of text.
5. **Cost & hosting** — 託管由製作者免費提供；OpenAI 的辨識費用由使用者自行負擔
   （自備金鑰）。Uses the real current OpenAI pricing for the model this tool
   actually uses (GPT Transcribe, $0.0045/minute, sourced from OpenAI's
   published pricing during this design) framed relatably ("一小時的影片，辨識
   費用還不到一杯咖啡的錢") rather than a currency-converted NTD figure, which
   would require assuming a specific, drifting exchange rate.
6. **CTA** — 開始使用 button → `/app`.

## Implementation notes

- Landing page: static Server Component, reuses the existing font/CSS
  setup already loaded in the app (jf open 粉圓, the existing design
  tokens in `globals.css`) — no new visual design system, consistent with
  how the glossary page reused existing component classes rather than
  inventing new ones.
- `useSupabaseAuth()`: a new small hook, single responsibility (the two
  Supabase auth calls + their loading/error state), consumed by both
  `AuthPanel.tsx` and the new login-prompt step component.
- The login-prompt "skip" state lives in `localStorage`, mirroring how
  `ApiKeyGate`'s key already persists there — no new persistence
  mechanism introduced.

## Testing

- No new backend logic — this is presentation plus one small shared hook.
  Verification is type-checking plus a manual walkthrough of the full
  sequence (fresh anonymous visit → login prompt → skip or log in → API
  key step → tool; and a returning-anonymous visit confirming the login
  prompt does not reappear), consistent with how the glossary page's UI
  layer was verified in the prior feature.
- `AuthPanel.tsx`'s modal behavior must be re-verified unchanged after the
  `useSupabaseAuth()` extraction — same visual behavior, same redirect
  target update (`?next=/app`).

## Open items for the implementation plan

- Exact login-prompt copy/wording — content detail, not architecture.
- Whether the login-prompt step and the API-key step live in one combined
  client component with internal step state, or as two separate
  components composed in `app/app/page.tsx` — an implementation-level
  file-structure decision, not a design-level one.
