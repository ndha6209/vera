-- VERA CLOUD: private online presence for the general administrator.
-- Run this migration once in the Supabase SQL Editor.

create table if not exists public.user_presence (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  last_seen timestamptz not null default now()
);

alter table public.user_presence enable row level security;

drop policy if exists "Users can insert own presence" on public.user_presence;
create policy "Users can insert own presence"
on public.user_presence for insert to authenticated
with check (user_id = auth.uid());

drop policy if exists "Users can update own presence" on public.user_presence;
create policy "Users can update own presence"
on public.user_presence for update to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

drop policy if exists "Admins can read presence" on public.user_presence;
create policy "Admins can read presence"
on public.user_presence for select to authenticated
using (public.current_role() = 'admin');

grant select, insert, update on public.user_presence to authenticated;
