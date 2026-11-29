-- HR manager notification center. Notifications are private to the employee manager account.
alter table public.hr_employee_documents add column if not exists expires_on date;
alter table public.hr_salary_settings add column if not exists payment_day smallint check (payment_day between 1 and 28);

create policy "HR manager reads own HR notifications" on public.app_notifications for select to authenticated
using (user_id=(select auth.uid()) and (select private.is_is_motors_employee_manager()));
create policy "HR manager updates own HR notifications" on public.app_notifications for update to authenticated
using (user_id=(select auth.uid()) and (select private.is_is_motors_employee_manager()))
with check (user_id=(select auth.uid()) and (select private.is_is_motors_employee_manager()));
create index if not exists app_notifications_user_created_idx on public.app_notifications(user_id,created_at desc);

create or replace function private.hr_notify_manager(p_kind text,p_title text,p_body text,p_dedupe_key text,p_metadata jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path=''
as $$
begin
 insert into public.app_notifications(user_id,kind,title,body,dedupe_key,metadata)
 select ur.user_id,p_kind,left(p_title,180),left(p_body,700),p_dedupe_key,coalesce(p_metadata,'{}'::jsonb)
 from private.user_roles ur where ur.role='employee_manager'
 and not exists(select 1 from public.app_notifications n where n.user_id=ur.user_id and n.dedupe_key=p_dedupe_key);
end; $$;
revoke all on function private.hr_notify_manager(text,text,text,text,jsonb) from public,anon,authenticated;

create or replace function private.hr_notification_event()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_name text;
begin
 if tg_table_name='hr_leave_requests' then
  select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
  perform private.hr_notify_manager('hr_leave','طلب إجازة جديد',v_name||' أرسل طلب إجازة من '||new.start_date::text||' إلى '||new.end_date::text||'.','hr-leave:'||new.id::text,jsonb_build_object('request_id',new.id,'employee_id',new.user_id));
 elsif tg_table_name='hr_payroll_entries' and new.entry_type='advance' then
  select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
  perform private.hr_notify_manager('hr_advance','طلب / تسجيل سلفة',v_name||' تم تسجيل سلفة بقيمة '||new.amount::text||' جنيه لشهر '||to_char(new.period_month,'YYYY-MM')||'.','hr-advance:'||new.id::text,jsonb_build_object('entry_id',new.id,'employee_id',new.user_id));
 elsif tg_table_name='employee_attendance' then
  if (new.clock_in_at at time zone 'Africa/Cairo')::time > time '12:15' then
   select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
   perform private.hr_notify_manager('hr_late','تأخر موظف عن موعد الحضور',v_name||' سجل الحضور متأخرًا بتاريخ '||new.attendance_date::text||'. وقت الحضور: '||to_char(new.clock_in_at at time zone 'Africa/Cairo','HH24:MI')||'.','hr-late:'||new.id::text,jsonb_build_object('attendance_id',new.id,'employee_id',new.user_id,'attendance_date',new.attendance_date));
  end if;
 end if;
 return new;
end; $$;
revoke all on function private.hr_notification_event() from public,anon,authenticated;

drop trigger if exists hr_leave_notify_manager on public.hr_leave_requests;
create trigger hr_leave_notify_manager after insert on public.hr_leave_requests for each row execute function private.hr_notification_event();
drop trigger if exists hr_advance_notify_manager on public.hr_payroll_entries;
create trigger hr_advance_notify_manager after insert on public.hr_payroll_entries for each row execute function private.hr_notification_event();
drop trigger if exists hr_late_notify_manager on public.employee_attendance;
create trigger hr_late_notify_manager after insert or update of clock_in_at on public.employee_attendance for each row when (new.clock_in_at is not null) execute function private.hr_notification_event();

create or replace function public.hr_manager_refresh_notifications()
returns integer language plpgsql security definer set search_path=''
as $$
declare v_manager uuid; v_today date := (now() at time zone 'Africa/Cairo')::date; v_count integer := 0; v_added integer := 0;
begin
 if not (select private.is_is_motors_employee_manager()) then raise exception 'not authorized' using errcode='42501'; end if;
 select ur.user_id into v_manager from private.user_roles ur where ur.user_id=(select auth.uid()) and ur.role='employee_manager';
 if v_manager is null then raise exception 'manager account not found' using errcode='42501'; end if;

 insert into public.app_notifications(user_id,kind,title,body,dedupe_key,metadata)
 select v_manager,'hr_task_overdue','مهمة متأخرة','المهمة "'||t.title||'" الخاصة بـ'||coalesce(p.full_name,'موظف')||' تجاوزت موعد التسليم '||t.due_date::text||'.',
 'hr-task-overdue:'||t.id::text,jsonb_build_object('task_id',t.id,'employee_id',t.assigned_to)
 from public.hr_tasks t left join public.hr_employee_profiles p on p.user_id=t.assigned_to
 where t.due_date<v_today and t.status in ('pending','in_progress')
 and not exists(select 1 from public.app_notifications n where n.user_id=v_manager and n.dedupe_key='hr-task-overdue:'||t.id::text);
 get diagnostics v_added = row_count; v_count := v_count + v_added;

 insert into public.app_notifications(user_id,kind,title,body,dedupe_key,metadata)
 select v_manager,'hr_document_expiry','مستند أو عقد يقترب من الانتهاء',coalesce(p.full_name,'موظف')||' · '||d.title||' — تاريخ الانتهاء '||d.expires_on::text||'.',
 'hr-document-expiry:'||d.id::text,jsonb_build_object('document_id',d.id,'employee_id',d.user_id,'expires_on',d.expires_on)
 from public.hr_employee_documents d left join public.hr_employee_profiles p on p.user_id=d.user_id
 where d.expires_on between v_today and v_today+30
 and not exists(select 1 from public.app_notifications n where n.user_id=v_manager and n.dedupe_key='hr-document-expiry:'||d.id::text);
 get diagnostics v_added = row_count; v_count := v_count + v_added;

 insert into public.app_notifications(user_id,kind,title,body,dedupe_key,metadata)
 select v_manager,'hr_payroll_due','موعد صرف الراتب يقترب','اقترب موعد صرف راتب '||s.employee_name||' المحدد يوم '||s.payment_day||' من الشهر.',
 'hr-payroll-due:'||s.id::text||':'||to_char(v_today,'YYYY-MM'),jsonb_build_object('salary_setting_id',s.id,'employee_id',s.user_id,'payment_day',s.payment_day)
 from public.hr_salary_settings s
 where s.payment_day is not null and extract(day from v_today)::integer between greatest(1,s.payment_day-3) and s.payment_day
 and not exists(select 1 from public.app_notifications n where n.user_id=v_manager and n.dedupe_key='hr-payroll-due:'||s.id::text||':'||to_char(v_today,'YYYY-MM'));
 get diagnostics v_added = row_count; v_count := v_count + v_added;
 return v_count;
end; $$;
revoke all on function public.hr_manager_refresh_notifications() from public,anon;
grant execute on function public.hr_manager_refresh_notifications() to authenticated;
