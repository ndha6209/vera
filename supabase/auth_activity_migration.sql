-- VERA CLOUD: تسجيل دخول وخروج المستخدمين في سجل العمليات.
-- يمكن تنفيذ هذا الملف أكثر من مرة بأمان.

create or replace function public.log_auth_activity(p_action text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if p_action not in ('LOGIN', 'LOGOUT') then
    raise exception 'Unsupported activity';
  end if;

  insert into public.audit_logs(actor_id, action, table_name, record_id, details)
  values (
    auth.uid(),
    p_action,
    'auth_sessions',
    auth.uid()::text,
    jsonb_build_object('source', 'VERA CLOUD')
  );
end;
$$;

revoke all on function public.log_auth_activity(text) from public;
grant execute on function public.log_auth_activity(text) to authenticated;
