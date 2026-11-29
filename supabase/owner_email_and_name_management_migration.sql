-- VERA CLOUD: owner email directory and safe account-name correction
begin;

create or replace function public.get_owner_private_emails()
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  if auth.uid() is distinct from 'b80b75c7-29e5-403d-98e8-20d3c0c7900c'::uuid then
    raise exception 'غير مصرح بعرض بيانات البريد الإلكتروني الخاصة.';
  end if;

  return jsonb_build_object(
    'students', coalesce((select jsonb_object_agg(id::text, email) from public.students), '{}'::jsonb),
    'teachers', coalesce((select jsonb_object_agg(id::text, email) from public.teachers), '{}'::jsonb),
    'requests', coalesce((select jsonb_object_agg(id::text, email) from public.course_registration_requests), '{}'::jsonb),
    'users', coalesce((select jsonb_object_agg(id::text, email) from auth.users where email is not null), '{}'::jsonb)
  );
end;
$$;

revoke all on function public.get_owner_private_emails() from public, anon;
grant execute on function public.get_owner_private_emails() to authenticated;

create or replace function public.sync_person_name_to_profile()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_table_name = 'students' and new.auth_user_id is not null then
    update public.profiles set full_name = new.full_name where id = new.auth_user_id;
  elsif tg_table_name = 'teachers' and new.profile_id is not null then
    update public.profiles set full_name = new.full_name where id = new.profile_id;
  end if;
  return new;
end;
$$;

drop trigger if exists students_sync_profile_name on public.students;
create trigger students_sync_profile_name
after update of full_name on public.students
for each row
when (old.full_name is distinct from new.full_name)
execute function public.sync_person_name_to_profile();

drop trigger if exists teachers_sync_profile_name on public.teachers;
create trigger teachers_sync_profile_name
after update of full_name on public.teachers
for each row
when (old.full_name is distinct from new.full_name)
execute function public.sync_person_name_to_profile();

create or replace function public.admin_update_profile_name(p_user_id uuid, p_full_name text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_name text := btrim(coalesce(p_full_name, ''));
begin
  if auth.uid() is distinct from 'b80b75c7-29e5-403d-98e8-20d3c0c7900c'::uuid
     and not exists (
       select 1 from public.profiles
       where id = auth.uid() and role = 'admin' and is_active = true
     ) then
    raise exception 'ليس لديك صلاحية تصحيح أسماء المستخدمين.';
  end if;

  if p_user_id is null or length(v_name) < 3 or length(v_name) > 160 then
    raise exception 'الاسم غير صالح. يجب أن يكون بين 3 و160 حرفاً.';
  end if;

  update public.profiles set full_name = v_name where id = p_user_id;
  if not found then
    raise exception 'لم يتم العثور على حساب المستخدم.';
  end if;

  update public.students set full_name = v_name where auth_user_id = p_user_id;
  update public.teachers set full_name = v_name where profile_id = p_user_id;
end;
$$;

revoke all on function public.admin_update_profile_name(uuid, text) from public, anon;
grant execute on function public.admin_update_profile_name(uuid, text) to authenticated;

commit;
