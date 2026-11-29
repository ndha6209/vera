-- VERA CLOUD: private email visibility for the primary owner only
-- Primary owner account UUID: b80b75c7-29e5-403d-98e8-20d3c0c7900c
-- Run this migration in the Supabase SQL Editor after the matching index.html update.

begin;

do $$
declare
  v_table text;
  v_columns text;
begin
  foreach v_table in array array['students','teachers','course_registration_requests'] loop
    if to_regclass('public.' || v_table) is not null then
      execute format('revoke select on table public.%I from public, anon, authenticated', v_table);
      select string_agg(format('%I', column_name), ', ')
        into v_columns
      from information_schema.columns
      where table_schema = 'public'
        and table_name = v_table
        and column_name <> 'email';

      if v_columns is not null then
        execute format('grant select (%s) on table public.%I to authenticated', v_columns, v_table);
      end if;
    end if;
  end loop;
end $$;

create or replace function public.get_owner_private_emails()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is distinct from 'b80b75c7-29e5-403d-98e8-20d3c0c7900c'::uuid then
    raise exception 'غير مصرح بعرض بيانات البريد الإلكتروني الخاصة.';
  end if;

  return jsonb_build_object(
    'students', coalesce(
      (select jsonb_object_agg(id::text, email) from public.students),
      '{}'::jsonb
    ),
    'teachers', coalesce(
      (select jsonb_object_agg(id::text, email) from public.teachers),
      '{}'::jsonb
    ),
    'requests', coalesce(
      (select jsonb_object_agg(id::text, email) from public.course_registration_requests),
      '{}'::jsonb
    )
  );
end;
$$;

revoke all on function public.get_owner_private_emails() from public, anon;
grant execute on function public.get_owner_private_emails() to authenticated;

commit;
