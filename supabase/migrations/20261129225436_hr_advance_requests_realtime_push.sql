create table if not exists public.hr_advance_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(14,2) not null check(amount > 0 and amount <= 1000000),
  period_month date not null check(extract(day from period_month)=1),
  reason text not null check(char_length(trim(reason)) between 3 and 1000),
  status text not null default 'pending' check(status in ('pending','approved','rejected','cancelled')),
  manager_note text not null default '' check(char_length(manager_note)<=1000),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists hr_advance_requests_user_created_idx on public.hr_advance_requests(user_id,created_at desc);
create index if not exists hr_advance_requests_status_created_idx on public.hr_advance_requests(status,created_at desc);
alter table public.hr_advance_requests enable row level security;
revoke all on public.hr_advance_requests from anon,authenticated;
grant select,insert,update on public.hr_advance_requests to authenticated;
create policy "HR managers manage advance requests" on public.hr_advance_requests for all to authenticated
 using ((select private.is_is_motors_employee_manager()))
 with check ((select private.is_is_motors_employee_manager()));
create policy "Employees read own advance requests" on public.hr_advance_requests for select to authenticated
 using (user_id=(select auth.uid()));
create policy "Employees submit own advance requests" on public.hr_advance_requests for insert to authenticated
 with check (user_id=(select auth.uid()) and status='pending' and reviewed_by is null and reviewed_at is null and manager_note='');

create policy "Users read own notifications" on public.app_notifications for select to authenticated
 using (user_id=(select auth.uid()));
create policy "Users update own notifications" on public.app_notifications for update to authenticated
 using (user_id=(select auth.uid())) with check (user_id=(select auth.uid()));
create policy "Users manage own push subscriptions" on public.push_subscriptions for all to authenticated
 using (user_id=(select auth.uid())) with check (user_id=(select auth.uid()));

create or replace function private.hr_notification_event()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_name text;
begin
 if tg_table_name='hr_leave_requests' then
  select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
  perform private.hr_notify_manager('hr_leave','طلب إجازة جديد',v_name||' أرسل طلب إجازة من '||new.start_date::text||' إلى '||new.end_date::text||'.','hr-leave:'||new.id::text,jsonb_build_object('request_id',new.id,'employee_id',new.user_id));
 elsif tg_table_name='hr_advance_requests' then
  select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
  perform private.hr_notify_manager('hr_advance_request','طلب سلفة جديد',v_name||' طلب سلفة بقيمة '||new.amount::text||' جنيه لشهر '||to_char(new.period_month,'YYYY-MM')||'.','hr-advance-request:'||new.id::text,jsonb_build_object('request_id',new.id,'employee_id',new.user_id,'amount',new.amount));
 elsif tg_table_name='hr_payroll_entries' and new.entry_type='advance' then
  select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
  perform private.hr_notify_manager('hr_advance','تسجيل سلفة',v_name||' تم تسجيل سلفة بقيمة '||new.amount::text||' جنيه لشهر '||to_char(new.period_month,'YYYY-MM')||'.','hr-advance:'||new.id::text,jsonb_build_object('entry_id',new.id,'employee_id',new.user_id));
 elsif tg_table_name='employee_attendance' then
  if (new.clock_in_at at time zone 'Africa/Cairo')::time > time '12:15' then
   select coalesce(p.full_name,'موظف') into v_name from public.hr_employee_profiles p where p.user_id=new.user_id;
   perform private.hr_notify_manager('hr_late','تأخر موظف عن موعد الحضور',v_name||' سجل الحضور متأخرًا بتاريخ '||new.attendance_date::text||'. وقت الحضور: '||to_char(new.clock_in_at at time zone 'Africa/Cairo','HH24:MI')||'.','hr-late:'||new.id::text,jsonb_build_object('attendance_id',new.id,'employee_id',new.user_id,'attendance_date',new.attendance_date));
  end if;
 end if;
 return new;
end; $$;
revoke all on function private.hr_notification_event() from public,anon,authenticated;

drop trigger if exists hr_advance_request_notify_manager on public.hr_advance_requests;
create trigger hr_advance_request_notify_manager after insert on public.hr_advance_requests for each row execute function private.hr_notification_event();

create or replace function private.hr_advance_request_status_notification()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if old.status is distinct from new.status and new.status in ('approved','rejected') then
  insert into public.app_notifications(user_id,kind,title,body,dedupe_key,metadata)
  values (
   new.user_id,'hr_advance_decision',
   case when new.status='approved' then 'تمت الموافقة على طلب السلفة' else 'تم رفض طلب السلفة' end,
   'طلب السلفة بقيمة '||new.amount::text||' جنيه لشهر '||to_char(new.period_month,'YYYY-MM')||
     case when new.manager_note<>'' then '. ملاحظة الإدارة: '||new.manager_note else '.' end,
   'hr-advance-decision:'||new.id::text||':'||new.status,
   jsonb_build_object('request_id',new.id,'status',new.status,'amount',new.amount)
  );
 end if;
 return new;
end; $$;
revoke all on function private.hr_advance_request_status_notification() from public,anon,authenticated;
drop trigger if exists hr_advance_request_notify_employee on public.hr_advance_requests;
create trigger hr_advance_request_notify_employee after update of status on public.hr_advance_requests
for each row execute function private.hr_advance_request_status_notification();

do $$
declare t text;
begin
 foreach t in array array['hr_employee_profiles','hr_leave_requests','employee_attendance','hr_salary_settings','hr_payroll_closures','hr_employee_documents','hr_payroll_entries','hr_tasks','hr_performance_reviews','hr_advance_requests'] loop
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
   execute format('alter publication supabase_realtime add table public.%I',t);
  end if;
 end loop;
end $$;
