-- VERA CLOUD: renumber all existing students by original registration date
-- Run once in Supabase SQL Editor. Student records and related UUID links remain unchanged.

begin;

-- Prevent new student records from being inserted while numbers are reassigned.
lock table public.students in access exclusive mode;

create sequence if not exists public.student_academic_no_seq
  as bigint
  start with 1
  increment by 1
  minvalue 1
  no cycle;

-- Move current values out of the target range first to avoid UNIQUE collisions.
update public.students
set student_no = '__RENUMBER__' || id::text;

-- Assign 0001, 0002, 0003... by oldest created_at first.
-- UUID is a stable tie-breaker when two records have the same timestamp.
with numbered_students as (
  select id,
         row_number() over (order by created_at asc, id asc) as new_number
  from public.students
)
update public.students as s
set student_no = lpad(n.new_number::text, 4, '0'),
    updated_at = now()
from numbered_students as n
where s.id = n.id;

-- Make the next newly registered student receive the number after the last existing student.
select setval(
  'public.student_academic_no_seq',
  greatest((select count(*) from public.students), 1),
  (select count(*) > 0 from public.students)
);

commit;

-- Verification: list students in their new academic-number order.
select student_no, full_name, created_at
from public.students
order by student_no::bigint asc;
