# Architectural Decisions

These are non-negotiable principles for this project. Future sessions
(human or AI) must not silently redesign or drift away from them. If one
of these needs to change, that's a deliberate conversation, not a default.

1. **Traditional Chinese, Taiwan usage, is the target output.**
   Not Simplified Chinese, not Hong Kong or Mainland phrasing/vocabulary
   conventions.

2. **Transcription accuracy and timestamp accuracy are separate
   problems, and may use separate components.**
   E.g. GPT Transcribe (or similar) for text quality, WhisperX (or
   similar) for word-level timing alignment. Don't assume one model must
   solve both.

3. **Timestamp data is source data.**
   It must not be silently recalculated after caption editing. Splitting
   or merging captions must preserve the existing underlying timing
   information rather than re-deriving new timestamps from scratch.

4. **This project outputs a standard SRT file only.**
   Final styling, animation, and rendering are the job of external
   applications (e.g. VLLO), not this project. Do not build a
   styling/rendering pipeline here.

5. ~~**Keep the project simple and local-first.**~~
   ~~No databases, no authentication, no cloud deployment, no unrelated~~
   ~~infrastructure — unless explicitly requested in a later milestone.~~
   Superseded by decision #7 below (explicit request, September 2026).

6. **Each milestone must be tested before proceeding to the next.**
   Don't stack unverified milestones on top of each other.

7. **Auth via Supabase; projects and glossary are persisted per user.**
   Users log in with Google only (email magic link was dropped —
   September 2026 — to avoid Supabase's low default email-sending rate
   limit and the shared sender address landing in spam; not worth
   custom SMTP for a small group of invited users when Google covers
   the same need). Each user's projects (elements JSON + transcript
   JSON) and their glossary are stored in Supabase. The editor still
   works without login (localStorage session), but saved projects
   require an account.

8. **OpenAI API keys are the user's responsibility and stay in the browser.**
   The app uses a BYOK (Bring Your Own Key) model. Each user enters their
   own OpenAI key, which is stored only in browser localStorage and sent
   per-request in a header. The key is never written to any database.
   WhisperX alignment and CKIP chunking run on a self-hosted always-on
   service (Fly.io); that cost is absorbed by the operator. (Originally
   planned as Replicate — revised during the hosted-pipeline migration
   design after finding the available Replicate model used a different,
   coarser alignment mechanism with no verified Chinese support. See
   docs/superpowers/specs/2026-09-10-hosted-pipeline-migration-design.md.)
