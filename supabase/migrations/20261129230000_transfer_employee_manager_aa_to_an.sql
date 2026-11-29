create or replace function private.is_is_motors_designated_employee()
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select (select auth.uid()) = '06ffcfdf-ca75-4e3e-9e23-240abd4694da'::uuid
     and exists (
       select 1 from private.user_roles r
       where r.user_id = (select auth.uid())
         and r.role = 'employee_manager'
     );
$function$;

update private.user_roles
set role = case
  when user_id = 'abaf32f3-2bd3-4e93-94c4-48645a00e089'::uuid then 'user'
  when user_id = '06ffcfdf-ca75-4e3e-9e23-240abd4694da'::uuid then 'employee_manager'
  else role
end
where user_id in (
  'abaf32f3-2bd3-4e93-94c4-48645a00e089'::uuid,
  '06ffcfdf-ca75-4e3e-9e23-240abd4694da'::uuid
);
