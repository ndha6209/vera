-- VERA CLOUD: required gender and unique phone for newly created accounts
-- Existing accounts are preserved. Run in Supabase SQL Editor.

begin;

alter table public.profiles
  add column if not exists gender text;

alter table public.profiles
  drop constraint if exists profiles_gender_allowed;

alter table public.profiles
  add constraint profiles_gender_allowed
  check (gender is null or gender in ('male','female'));

create or replace function public.vera_normalize_phone(p_phone text)
returns text
language sql
immutable
strict
as $$
  select regexp_replace(p_phone, '[^0-9]', '', 'g');
$$;

-- Stop safely rather than silently changing or deleting any existing account data.
do $$
begin
  if exists (
    select public.vera_normalize_phone(phone) as normalized_phone
    from public.profiles
    where phone is not null
      and public.vera_normalize_phone(phone) <> ''
    group by public.vera_normalize_phone(phone)
    having count(*) > 1
  ) then
    raise exception 'يوجد رقم هاتف مكرر مسبقاً في profiles. عالج التكرار قبل إعادة تشغيل هذا التحديث.';
  end if;
end
$$;

create unique index if not exists profiles_phone_normalized_unique
  on public.profiles (public.vera_normalize_phone(phone))
  where phone is not null
    and public.vera_normalize_phone(phone) <> '';

create or replace function public.validate_new_profile_contact()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE'
     and new.phone is not distinct from old.phone
     and new.gender is not distinct from old.gender then
    return new;
  end if;

  if nullif(btrim(coalesce(new.phone, '')), '') is null
     or length(public.vera_normalize_phone(new.phone)) < 7 then
    raise exception 'رقم الهاتف إلزامي ويجب أن يحتوي على 7 أرقام على الأقل.';
  end if;

  if new.gender is null or new.gender not in ('male','female') then
    raise exception 'اختيار الجنس إلزامي: ذكر أو أنثى.';
  end if;

  return new;
end;
$$;

drop trigger if exists profiles_validate_contact on public.profiles;
create trigger profiles_validate_contact
before insert or update of phone, gender on public.profiles
for each row execute function public.validate_new_profile_contact();

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles(id, full_name, phone, gender, role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email,'@',1)),
    nullif(btrim(new.raw_user_meta_data->>'phone'), ''),
    new.raw_user_meta_data->>'gender',
    'student'
  )
  on conflict(id) do nothing;
  return new;
end;
$$;

commit;
