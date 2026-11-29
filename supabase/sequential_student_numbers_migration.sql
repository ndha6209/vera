-- VERA CLOUD: sequential academic numbers for students
-- Run once in Supabase SQL Editor. Existing student numbers are preserved.

create sequence if not exists public.student_academic_no_seq
  as bigint
  start with 1
  increment by 1
  minvalue 1
  no cycle;

select setval(
  'public.student_academic_no_seq',
  coalesce((select max(student_no::bigint)
            from public.students
            where student_no ~ '^[0-9]+$'), 1),
  exists (select 1 from public.students where student_no ~ '^[0-9]+$')
);

create or replace function public.review_course_registration(
  p_request_id uuid,
  p_decision text,
  p_course_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_request public.course_registration_requests%rowtype;
  v_student_id uuid;
  v_student_no text;
  v_course_title text;
begin
  if auth.uid() is null or public.current_role() not in ('admin','registrar') then
    raise exception 'غير مصرح بمراجعة طلبات التسجيل.';
  end if;

  if p_decision not in ('approve','reject') then
    raise exception 'قرار المراجعة غير صالح.';
  end if;

  select * into v_request
  from public.course_registration_requests
  where id = p_request_id
  for update;

  if not found then
    raise exception 'طلب التسجيل غير موجود.';
  end if;

  if v_request.status <> 'pending' then
    raise exception 'تمت مراجعة هذا الطلب مسبقاً.';
  end if;

  if p_decision = 'reject' then
    update public.course_registration_requests
       set status = 'rejected',
           reviewed_by = auth.uid(),
           reviewed_at = now()
     where id = p_request_id;
    return jsonb_build_object('ok', true, 'status', 'rejected');
  end if;

  if p_course_id is null then
    raise exception 'اختر الدورة الأكاديمية المراد تسجيل الطالب فيها.';
  end if;

  select title into v_course_title
  from public.courses
  where id = p_course_id and status = 'active';

  if v_course_title is null then
    raise exception 'الدورة الأكاديمية غير موجودة أو غير نشطة.';
  end if;

  -- Sequential numeric academic number: 0001, 0002, 0003...
  v_student_no := lpad(nextval('public.student_academic_no_seq')::text, 4, '0');

  insert into public.students (
    student_no, full_name, email, phone, status, notes, created_by
  ) values (
    v_student_no,
    v_request.full_name,
    nullif(trim(coalesce(v_request.email, '')), ''),
    v_request.phone,
    'active',
    concat_ws(E'\n', nullif(trim(coalesce(v_request.notes, '')), ''),
      'طلب تسجيل: ' || v_request.course_title),
    auth.uid()
  )
  returning id into v_student_id;

  insert into public.enrollments (student_id, course_id, status)
  values (v_student_id, p_course_id, 'active');

  update public.course_registration_requests
     set status = 'approved',
         reviewed_by = auth.uid(),
         reviewed_at = now(),
         student_id = v_student_id,
         course_id = p_course_id
   where id = p_request_id;

  return jsonb_build_object(
    'ok', true,
    'status', 'approved',
    'student_id', v_student_id,
    'student_no', v_student_no,
    'course_id', p_course_id
  );
end;
$$;

revoke all on function public.review_course_registration(uuid, text, uuid) from public, anon;
grant execute on function public.review_course_registration(uuid, text, uuid) to authenticated;
