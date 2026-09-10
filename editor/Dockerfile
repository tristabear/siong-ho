# Dockerfile
#
# Multi-stage build for the Next.js editor app, deployed as its own Fly.io
# app (separate from the pipeline service's `caption-tool-pipeline` app —
# see ../Dockerfile and ../fly.toml for that one).
#
# Next.js inlines NEXT_PUBLIC_* env vars into the client JS bundle at BUILD
# time, so those two vars must be passed as --build-arg at `docker build` /
# `fly deploy` time. Every other env var this app reads (PIPELINE_SERVICE_URL,
# PIPELINE_SHARED_SECRET, UPSTASH_REDIS_REST_URL, UPSTASH_REDIS_REST_TOKEN) is
# read only at request time via process.env in server-only code, so those
# stay regular Fly secrets and are deliberately NOT build args here.

FROM node:22-slim AS build

WORKDIR /app

# Install dependencies first so this layer is cached across source changes.
COPY package.json package-lock.json ./
RUN npm ci

COPY . .

# Build-time-only public vars — see note above. Values are supplied via
# `--build-arg` (or Fly's build.args in fly.toml) and are NOT secret-safe:
# they end up readable in the built client bundle, which is expected since
# they're the Supabase anon/public URL and key.
ARG NEXT_PUBLIC_SUPABASE_URL
ARG NEXT_PUBLIC_SUPABASE_ANON_KEY
ENV NEXT_PUBLIC_SUPABASE_URL=${NEXT_PUBLIC_SUPABASE_URL}
ENV NEXT_PUBLIC_SUPABASE_ANON_KEY=${NEXT_PUBLIC_SUPABASE_ANON_KEY}

RUN npm run build

# ---------------------------------------------------------------------------

FROM node:22-slim AS runtime

WORKDIR /app

ENV NODE_ENV=production
ENV PORT=8080
ENV HOSTNAME=0.0.0.0

# Standalone output convention (see next.config.ts's `output: "standalone"`):
# .next/standalone holds a pruned node_modules plus a minimal server.js;
# public/ and .next/static are not included there by default and must be
# copied in separately.
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static
COPY --from=build /app/public ./public

EXPOSE 8080

CMD ["node", "server.js"]
