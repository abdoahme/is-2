-- HR-only feature expansion. The migration has been applied to the linked Supabase project.
create table if not exists public.hr_employee_documents (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 title text not null check(char_length(trim(title)) between 2 and 160),
 document_type text not null default 'other' check(document_type in ('contract','id','certificate','warning','other')),
 file_path text not null unique,
 uploaded_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 constraint hr_employee_documents_path_owner check(file_path like user_id::text || '/%')
);
create index if not exists hr_employee_documents_user_created_idx on public.hr_employee_documents(user_id,created_at desc);
alter table public.hr_employee_documents enable row level security;
revoke all on public.hr_employee_documents from anon,authenticated;
grant select,insert,update,delete on public.hr_employee_documents to authenticated;
create policy "HR managers manage employee documents" on public.hr_employee_documents for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own HR documents" on public.hr_employee_documents for select to authenticated using(user_id=(select auth.uid()));

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('hr-employee-documents','hr-employee-documents',false,20971520,array['application/pdf','image/jpeg','image/png','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
on conflict(id) do update set public=false,file_size_limit=20971520,allowed_mime_types=excluded.allowed_mime_types;
create policy "HR managers manage HR employee documents" on storage.objects for all to authenticated
 using(bucket_id='hr-employee-documents' and (select private.is_is_motors_employee_manager()))
 with check(bucket_id='hr-employee-documents' and (select private.is_is_motors_employee_manager()));
create policy "Employees read own HR employee documents" on storage.objects for select to authenticated
 using(bucket_id='hr-employee-documents' and (storage.foldername(name))[1]=(select auth.uid())::text);

create table if not exists public.hr_payroll_entries (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 period_month date not null check(extract(day from period_month)=1),
 entry_type text not null check(entry_type in ('advance','bonus','deduction','advance_repayment')),
 amount numeric(14,2) not null check(amount>0),
 effective_date date not null default (now() at time zone 'Africa/Cairo')::date,
 description text not null default '' check(char_length(description)<=1000),
 status text not null default 'approved' check(status in ('pending','approved','paid','cancelled')),
 created_by uuid not null references auth.users(id),
 approved_by uuid references auth.users(id),
 approved_at timestamptz,
 created_at timestamptz not null default now()
);
create index if not exists hr_payroll_entries_user_period_idx on public.hr_payroll_entries(user_id,period_month desc,status);
alter table public.hr_payroll_entries enable row level security;
revoke all on public.hr_payroll_entries from anon,authenticated;
grant select,insert,update,delete on public.hr_payroll_entries to authenticated;
create policy "HR managers manage payroll entries" on public.hr_payroll_entries for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own payroll entries" on public.hr_payroll_entries for select to authenticated using(user_id=(select auth.uid()));

create table if not exists public.hr_tasks (
 id uuid primary key default gen_random_uuid(),
 assigned_to uuid not null references auth.users(id) on delete cascade,
 title text not null check(char_length(trim(title)) between 2 and 180),
 description text not null default '' check(char_length(description)<=2000),
 due_date date,
 priority text not null default 'normal' check(priority in ('low','normal','high','urgent')),
 status text not null default 'pending' check(status in ('pending','in_progress','completed','cancelled')),
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 completed_at timestamptz
);
create index if not exists hr_tasks_assigned_status_idx on public.hr_tasks(assigned_to,status,due_date);
alter table public.hr_tasks enable row level security;
revoke all on public.hr_tasks from anon,authenticated;
grant select,insert,update,delete on public.hr_tasks to authenticated;
create policy "HR managers manage employee tasks" on public.hr_tasks for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own tasks" on public.hr_tasks for select to authenticated using(assigned_to=(select auth.uid()));

create or replace function public.hr_employee_update_task_status(p_task_id uuid,p_status text)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if (select auth.uid()) is null or p_status not in ('pending','in_progress','completed') then
  raise exception 'invalid task status' using errcode='22023';
 end if;
 update public.hr_tasks set status=p_status,updated_at=pg_catalog.now(),
  completed_at=case when p_status='completed' then pg_catalog.now() else null end
 where id=p_task_id and assigned_to=(select auth.uid());
 if not found then raise exception 'task not found or not assigned to this employee' using errcode='42501'; end if;
end;
$$;
revoke all on function public.hr_employee_update_task_status(uuid,text) from public,anon;
grant execute on function public.hr_employee_update_task_status(uuid,text) to authenticated;

create table if not exists public.hr_performance_reviews (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 review_period date not null check(extract(day from review_period)=1),
 score numeric(5,2) not null check(score between 0 and 100),
 strengths text not null default '' check(char_length(strengths)<=2000),
 improvement_areas text not null default '' check(char_length(improvement_areas)<=2000),
 goals text not null default '' check(char_length(goals)<=2000),
 reviewer_id uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 unique(user_id,review_period)
);
create index if not exists hr_performance_reviews_user_period_idx on public.hr_performance_reviews(user_id,review_period desc);
alter table public.hr_performance_reviews enable row level security;
revoke all on public.hr_performance_reviews from anon,authenticated;
grant select,insert,update,delete on public.hr_performance_reviews to authenticated;
create policy "HR managers manage performance reviews" on public.hr_performance_reviews for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own performance reviews" on public.hr_performance_reviews for select to authenticated using(user_id=(select auth.uid()));

drop policy if exists "Designated HR manager manages employee profiles" on public.hr_employee_profiles;
create policy "HR managers manage employee profiles" on public.hr_employee_profiles for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own HR profile" on public.hr_employee_profiles for select to authenticated using(user_id=(select auth.uid()));

drop policy if exists "Designated HR manager reads all leave requests" on public.hr_leave_requests;
create policy "HR managers read all leave requests" on public.hr_leave_requests for select to authenticated using((select private.is_is_motors_employee_manager()));
drop policy if exists "Designated HR manager reviews leave requests" on public.hr_leave_requests;
create policy "HR managers review leave requests" on public.hr_leave_requests for update to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));

drop policy if exists "Designated HR manager reads team attendance" on public.employee_attendance;
create policy "HR managers read team attendance" on public.employee_attendance for select to authenticated using((select private.is_is_motors_employee_manager()));

drop policy if exists "Designated HR manager manages salary settings" on public.hr_salary_settings;
create policy "HR managers manage salary settings" on public.hr_salary_settings for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own salary setting" on public.hr_salary_settings for select to authenticated using(user_id=(select auth.uid()));

drop policy if exists "Designated HR manager manages payroll closures" on public.hr_payroll_closures;
create policy "HR managers manage payroll closures" on public.hr_payroll_closures for all to authenticated
 using((select private.is_is_motors_employee_manager())) with check((select private.is_is_motors_employee_manager()));
create policy "Employees read own payroll closures" on public.hr_payroll_closures for select to authenticated using(user_id=(select auth.uid()));

create policy "HR managers append HR audit logs" on public.audit_logs for insert to authenticated
 with check(user_id=(select auth.uid()) and (select private.is_is_motors_employee_manager()));
create policy "HR managers read own HR audit logs" on public.audit_logs for select to authenticated
 using(user_id=(select auth.uid()) and (select private.is_is_motors_employee_manager()));
