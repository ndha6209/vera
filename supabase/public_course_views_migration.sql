-- Track unique visitors for public free courses without collecting personal information.
create table if not exists public.public_course_views (
  course_id uuid not null references public.public_site_content(id) on delete cascade,
  visitor_id uuid not null,
  first_seen_at timestamptz not null default now(),
  primary key (course_id, visitor_id)
);

alter table public.public_course_views enable row level security;

drop policy if exists "Admins can read public course views" on public.public_course_views;
create policy "Admins can read public course views"
on public.public_course_views
for select
to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin'
  )
);

create or replace function public.track_public_course_view(
  p_course_id uuid,
  p_visitor_id uuid
) returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  if p_visitor_id is null then
    raise exception 'visitor id is required';
  end if;

  if not exists (
    select 1 from public.public_site_content c
    where c.id = p_course_id
      and c.content_type = 'course'
      and c.is_active = true
      and (
        lower(coalesce(c.body, '')) like '%مجاني%'
        or lower(coalesce(c.body, '')) like '%free%'
        or lower(coalesce(c.body, '')) ~ '"course_price"\s*:\s*"0(\.0+)?'
      )
  ) then
    raise exception 'course is not an active free course';
  end if;

  insert into public.public_course_views(course_id, visitor_id)
  values (p_course_id, p_visitor_id)
  on conflict (course_id, visitor_id) do nothing;

  select count(*)::integer into v_count
  from public.public_course_views
  where course_id = p_course_id;

  return v_count;
end;
$$;

revoke all on function public.track_public_course_view(uuid, uuid) from public;
grant execute on function public.track_public_course_view(uuid, uuid) to anon, authenticated;
grant select on public.public_course_views to authenticated;
