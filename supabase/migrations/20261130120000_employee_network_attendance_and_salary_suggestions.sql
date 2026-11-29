alter table public.employee_attendance
  add column if not exists network_ip inet;

drop policy if exists "Employees read own attendance" on public.employee_attendance;
create policy "Employees read own attendance"
on public.employee_attendance for select to authenticated
using (user_id = (select auth.uid()));

create table if not exists public.hr_salary_settings (
  id uuid primary key default gen_random_uuid(),
  employee_name text not null unique check (char_length(trim(employee_name)) between 2 and 160),
  monthly_salary numeric(12,2) not null check (monthly_salary >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.hr_salary_settings enable row level security;
revoke all on public.hr_salary_settings from anon, authenticated;
grant select, insert, update, delete on public.hr_salary_settings to authenticated;
drop policy if exists "Designated HR manager manages salary settings" on public.hr_salary_settings;
create policy "Designated HR manager manages salary settings"
on public.hr_salary_settings for all to authenticated
using ((select private.is_is_motors_designated_employee()))
with check ((select private.is_is_motors_designated_employee()));

insert into public.hr_salary_settings(employee_name, monthly_salary)
values ('سلمى',5000),('يحيا',5000),('محمد',5000)
on conflict (employee_name) do update
set monthly_salary=excluded.monthly_salary, updated_at=now();
