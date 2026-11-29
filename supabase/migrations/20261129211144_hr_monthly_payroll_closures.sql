alter table public.hr_salary_settings
  add column if not exists user_id uuid references auth.users(id) on delete set null;
create unique index if not exists hr_salary_settings_user_id_uidx
  on public.hr_salary_settings(user_id) where user_id is not null;

create table if not exists public.hr_payroll_closures (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  period_month date not null check (extract(day from period_month) = 1),
  employee_name text not null,
  monthly_salary numeric(12,2) not null check (monthly_salary >= 0),
  attendance_days integer not null default 0 check (attendance_days >= 0),
  late_days integer not null default 0 check (late_days >= 0),
  late_minutes integer not null default 0 check (late_minutes >= 0),
  incomplete_checkout_days integer not null default 0 check (incomplete_checkout_days >= 0),
  proposed_deduction numeric(12,2) not null default 0 check (proposed_deduction >= 0),
  suggested_net_salary numeric(12,2) not null default 0 check (suggested_net_salary >= 0),
  status text not null default 'closed' check (status in ('closed','approved','paid')),
  closed_by uuid not null references auth.users(id),
  closed_at timestamptz not null default now(),
  notes text not null default '',
  unique(user_id, period_month)
);
alter table public.hr_payroll_closures enable row level security;
revoke all on public.hr_payroll_closures from anon, authenticated;
grant select, insert, update on public.hr_payroll_closures to authenticated;
drop policy if exists "Designated HR manager manages payroll closures" on public.hr_payroll_closures;
create policy "Designated HR manager manages payroll closures"
on public.hr_payroll_closures for all to authenticated
using ((select private.is_is_motors_designated_employee()))
with check ((select private.is_is_motors_designated_employee()));
