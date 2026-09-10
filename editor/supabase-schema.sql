-- Run this in your Supabase project → SQL editor.
-- Creates the tables, RLS policies, and auto-update trigger.

create table public.projects (
  id          uuid        primary key default gen_random_uuid(),
  user_id     uuid        references auth.users(id) on delete cascade not null,
  name        text        not null,
  file_name   text        not null,
  elements    jsonb       not null default '[]'::jsonb,
  transcript  jsonb,
  max_chars_per_line integer not null default 6,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table public.glossary_entries (
  id          uuid        primary key default gen_random_uuid(),
  user_id     uuid        references auth.users(id) on delete cascade not null,
  source      text        not null,
  target      text        not null,
  created_at  timestamptz not null default now(),
  unique (user_id, source)
);

alter table public.projects         enable row level security;
alter table public.glossary_entries enable row level security;

create policy "users_own_projects" on public.projects
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

create policy "users_own_glossary" on public.glossary_entries
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger projects_updated_at
  before update on public.projects
  for each row execute function public.set_updated_at();
