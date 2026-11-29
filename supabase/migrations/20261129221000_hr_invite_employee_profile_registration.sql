update public.hr_salary_settings set employee_name='يحيى', updated_at=now() where employee_name='يحيا';
create or replace function public.hr_register_employee_profile(
  p_user_id uuid,
  p_full_name text,
  p_monthly_salary numeric
) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or length(trim(coalesce(p_full_name,''))) < 2
     or p_monthly_salary is null or p_monthly_salary < 0 then
    raise exception 'invalid employee profile data' using errcode = '22023';
  end if;
  insert into private.user_roles(user_id, role)
  values (p_user_id, 'user')
  on conflict (user_id) do update set role = 'user';
  insert into public.hr_employee_profiles(
    user_id, full_name, phone, department, job_title, employment_status, notes
  ) values (p_user_id, trim(p_full_name), '', '', '', 'active', '')
  on conflict (user_id) do update
  set full_name = excluded.full_name, employment_status = 'active', updated_at = now();
  insert into public.hr_salary_settings(employee_name, monthly_salary, user_id, updated_at)
  values (trim(p_full_name), p_monthly_salary, p_user_id, now())
  on conflict (employee_name) do update
  set monthly_salary = excluded.monthly_salary,
      user_id = excluded.user_id,
      updated_at = now();
end;
$$;
revoke all on function public.hr_register_employee_profile(uuid,text,numeric) from public, anon, authenticated;
grant execute on function public.hr_register_employee_profile(uuid,text,numeric) to service_role;
