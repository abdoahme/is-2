create table if not exists public.hr_employee_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null check (char_length(trim(full_name)) between 2 and 160),
  phone text not null default '' check (char_length(phone) <= 30),
  department text not null default '' check (char_length(department) <= 100),
  job_title text not null default '' check (char_length(job_title) <= 100),
  hire_date date,
  employment_status text not null default 'active' check (employment_status in ('active','on_leave','inactive')),
  notes text not null default '' check (char_length(notes) <= 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.hr_employee_profiles enable row level security;
drop policy if exists "Designated HR manager manages employee profiles" on public.hr_employee_profiles;
create policy "Designated HR manager manages employee profiles"
on public.hr_employee_profiles for all to authenticated
using ((select private.is_is_motors_designated_employee()))
with check ((select private.is_is_motors_designated_employee()));

create table if not exists public.hr_leave_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  leave_type text not null check (leave_type in ('annual','sick','emergency','unpaid','other')),
  start_date date not null,
  end_date date not null,
  reason text not null default '' check (char_length(reason) <= 1000),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  manager_note text not null default '' check (char_length(manager_note) <= 1000),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint hr_leave_dates_valid check (end_date >= start_date)
);
alter table public.hr_leave_requests enable row level security;
drop policy if exists "Employees read own HR leave requests" on public.hr_leave_requests;
create policy "Employees read own HR leave requests"
on public.hr_leave_requests for select to authenticated
using (user_id = (select auth.uid()));
drop policy if exists "Employees submit own HR leave requests" on public.hr_leave_requests;
create policy "Employees submit own HR leave requests"
on public.hr_leave_requests for insert to authenticated
with check (user_id = (select auth.uid()) and status = 'pending' and reviewed_by is null and reviewed_at is null);
drop policy if exists "Designated HR manager reads all leave requests" on public.hr_leave_requests;
create policy "Designated HR manager reads all leave requests"
on public.hr_leave_requests for select to authenticated
using ((select private.is_is_motors_designated_employee()));
drop policy if exists "Designated HR manager reviews leave requests" on public.hr_leave_requests;
create policy "Designated HR manager reviews leave requests"
on public.hr_leave_requests for update to authenticated
using ((select private.is_is_motors_designated_employee()))
with check ((select private.is_is_motors_designated_employee()));

drop policy if exists "Designated HR manager reads team attendance" on public.employee_attendance;
create policy "Designated HR manager reads team attendance"
on public.employee_attendance for select to authenticated
using ((select private.is_is_motors_designated_employee()));

grant select, insert, update, delete on public.hr_employee_profiles to authenticated;
grant select, insert, update on public.hr_leave_requests to authenticated;
