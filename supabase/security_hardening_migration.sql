-- VERA CLOUD: security hardening for role-scoped academic access
-- Safe to re-run. Changes policies only; does not modify or delete user/business records.
-- Apply in Supabase SQL Editor after reviewing the existing role assignments.

begin;

-- Teachers may manage only courses assigned to their teacher profile.
create or replace function public.can_manage_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(
    public.current_role() = 'admin'
    or (
      public.current_role() = 'teacher'
      and exists (
        select 1
        from public.courses c
        join public.teachers t on t.id = c.teacher_id
        where c.id = p_course_id
          and t.profile_id = auth.uid()
      )
    ),
    false
  );
$$;

revoke all on function public.can_manage_course(uuid) from public, anon;
grant execute on function public.can_manage_course(uuid) to authenticated;

-- Enrollments: administrators and student affairs manage all; teachers see
-- only enrollments in their assigned courses; students see only their own.
drop policy if exists "staff manage enrollments" on public.enrollments;
drop policy if exists "students read own enrollments" on public.enrollments;
drop policy if exists "student read own enrollments" on public.enrollments;
drop policy if exists "admin registrar manage enrollments" on public.enrollments;
drop policy if exists "teachers read assigned enrollments" on public.enrollments;
drop policy if exists "students read linked enrollments" on public.enrollments;

create policy "admin registrar manage enrollments"
on public.enrollments for all to authenticated
using (public.current_role() in ('admin','registrar'))
with check (public.current_role() in ('admin','registrar'));

create policy "teachers read assigned enrollments"
on public.enrollments for select to authenticated
using (
  public.current_role() = 'teacher'
  and public.can_manage_course(course_id)
);

create policy "students read linked enrollments"
on public.enrollments for select to authenticated
using (
  exists (
    select 1 from public.students s
    where s.id = enrollments.student_id
      and s.auth_user_id = auth.uid()
  )
);

-- Attendance: teachers can work only with the attendance of their own courses.
drop policy if exists "staff manage attendance" on public.attendance;
drop policy if exists "admin registrar manage attendance" on public.attendance;
drop policy if exists "teachers manage assigned attendance" on public.attendance;
drop policy if exists "students read own attendance" on public.attendance;

create policy "admin registrar manage attendance"
on public.attendance for all to authenticated
using (public.current_role() in ('admin','registrar'))
with check (public.current_role() in ('admin','registrar'));

create policy "teachers manage assigned attendance"
on public.attendance for all to authenticated
using (
  public.current_role() = 'teacher'
  and exists (
    select 1
    from public.enrollments e
    where e.id = attendance.enrollment_id
      and public.can_manage_course(e.course_id)
  )
)
with check (
  public.current_role() = 'teacher'
  and exists (
    select 1
    from public.enrollments e
    where e.id = attendance.enrollment_id
      and public.can_manage_course(e.course_id)
  )
);

create policy "students read own attendance"
on public.attendance for select to authenticated
using (
  exists (
    select 1
    from public.enrollments e
    join public.students s on s.id = e.student_id
    where e.id = attendance.enrollment_id
      and s.auth_user_id = auth.uid()
  )
);

-- Exams: published exams are visible only to enrolled students; teachers
-- are restricted to their own courses; admin and student affairs retain oversight.
drop policy if exists "read published exams" on public.exams;
drop policy if exists "admin teacher manage exams" on public.exams;
drop policy if exists "role scoped read exams" on public.exams;
drop policy if exists "admin teachers manage assigned exams" on public.exams;

create policy "role scoped read exams"
on public.exams for select to authenticated
using (
  public.current_role() in ('admin','registrar')
  or public.can_manage_course(course_id)
  or (
    is_published
    and public.current_role() = 'student'
    and exists (
      select 1
      from public.enrollments e
      join public.students s on s.id = e.student_id
      where e.course_id = exams.course_id
        and s.auth_user_id = auth.uid()
    )
  )
);

create policy "admin teachers manage assigned exams"
on public.exams for all to authenticated
using (
  public.current_role() = 'admin'
  or public.can_manage_course(course_id)
)
with check (
  public.current_role() = 'admin'
  or public.can_manage_course(course_id)
);

-- Questions follow the visibility of their parent exam and course.
drop policy if exists "read exam questions" on public.questions;
drop policy if exists "admin teacher manage questions" on public.questions;
drop policy if exists "role scoped read exam questions" on public.questions;
drop policy if exists "admin teachers manage assigned questions" on public.questions;

create policy "role scoped read exam questions"
on public.questions for select to authenticated
using (
  exists (
    select 1
    from public.exams e
    where e.id = questions.exam_id
      and (
        public.current_role() in ('admin','registrar')
        or public.can_manage_course(e.course_id)
        or (
          e.is_published
          and public.current_role() = 'student'
          and exists (
            select 1
            from public.enrollments en
            join public.students s on s.id = en.student_id
            where en.course_id = e.course_id
              and s.auth_user_id = auth.uid()
          )
        )
      )
  )
);

create policy "admin teachers manage assigned questions"
on public.questions for all to authenticated
using (
  exists (
    select 1 from public.exams e
    where e.id = questions.exam_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
)
with check (
  exists (
    select 1 from public.exams e
    where e.id = questions.exam_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
);

-- Answer keys must never be available to students. Teachers are limited to
-- exams belonging to courses assigned to them.
drop policy if exists "teachers manage answer keys" on public.exam_answer_keys;
drop policy if exists "admin teachers manage assigned answer keys" on public.exam_answer_keys;

create policy "admin teachers manage assigned answer keys"
on public.exam_answer_keys for all to authenticated
using (
  exists (
    select 1
    from public.questions q
    join public.exams e on e.id = q.exam_id
    where q.id = exam_answer_keys.question_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
)
with check (
  exists (
    select 1
    from public.questions q
    join public.exams e on e.id = q.exam_id
    where q.id = exam_answer_keys.question_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
);

-- Exam attempts: fix identity checks to use the immutable auth user link,
-- not matching display names. Students may read only their own attempts.
drop policy if exists "students own attempts and staff" on public.exam_attempts;
drop policy if exists "students create own attempts" on public.exam_attempts;
drop policy if exists "students update own attempts" on public.exam_attempts;
drop policy if exists "role scoped read exam attempts" on public.exam_attempts;
drop policy if exists "admin teachers update assigned attempts" on public.exam_attempts;
drop policy if exists "admin delete exam attempts" on public.exam_attempts;

create policy "role scoped read exam attempts"
on public.exam_attempts for select to authenticated
using (
  public.current_role() in ('admin','registrar')
  or exists (
    select 1
    from public.exams e
    where e.id = exam_attempts.exam_id
      and public.can_manage_course(e.course_id)
  )
  or exists (
    select 1
    from public.students s
    where s.id = exam_attempts.student_id
      and s.auth_user_id = auth.uid()
  )
);

create policy "admin teachers update assigned attempts"
on public.exam_attempts for update to authenticated
using (
  exists (
    select 1 from public.exams e
    where e.id = exam_attempts.exam_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
)
with check (
  exists (
    select 1 from public.exams e
    where e.id = exam_attempts.exam_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
);

create policy "admin delete exam attempts"
on public.exam_attempts for delete to authenticated
using (public.current_role() = 'admin');

-- Students do not receive direct write access to answer/marking rows.
-- Exam submission should be added later through a validated server-side RPC.
drop policy if exists "answers own or staff" on public.exam_answers;
drop policy if exists "admin teachers manage assigned answers" on public.exam_answers;

create policy "admin teachers manage assigned answers"
on public.exam_answers for all to authenticated
using (
  exists (
    select 1
    from public.exam_attempts a
    join public.exams e on e.id = a.exam_id
    where a.id = exam_answers.attempt_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
)
with check (
  exists (
    select 1
    from public.exam_attempts a
    join public.exams e on e.id = a.exam_id
    where a.id = exam_answers.attempt_id
      and (
        public.current_role() = 'admin'
        or public.can_manage_course(e.course_id)
      )
  )
);

-- Enforce announcement audience in the database, not only in the interface.
drop policy if exists "read announcements" on public.announcements;
drop policy if exists "role scoped read announcements" on public.announcements;

create policy "role scoped read announcements"
on public.announcements for select to authenticated
using (
  public.current_role() is not null
  and (
    public.current_role() in ('admin','registrar')
    or audience = 'all'
    or (audience = 'students' and public.current_role() = 'student')
    or (audience = 'teachers' and public.current_role() = 'teacher')
  )
);

commit;

-- Verification queries (read-only):
-- select tablename, policyname, cmd from pg_policies
-- where schemaname = 'public'
--   and tablename in ('enrollments','attendance','exams','questions',
--                     'exam_answer_keys','exam_attempts','exam_answers','announcements')
-- order by tablename, policyname;
