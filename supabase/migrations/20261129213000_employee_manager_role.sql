alter table private.user_roles drop constraint user_roles_role_check;
alter table private.user_roles add constraint user_roles_role_check
  check (role = any (array['admin'::text, 'user'::text, 'suspended'::text, 'employee_manager'::text]));

create or replace function private.is_is_motors_employee_manager()
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (select 1 from private.user_roles r
    where r.user_id = (select auth.uid()) and r.role = 'employee_manager');
$function$;

create or replace function private.can_manage_is_motors_employees()
returns boolean language sql stable security definer set search_path = ''
as $function$
  select coalesce(private.is_is_motors_admin(), false)
      or coalesce(private.is_is_motors_employee_manager(), false);
$function$;

create or replace function public.admin_list_is_motors_users()
returns table(user_id uuid,email text,role text,created_at timestamptz,total_requests bigint,pending_requests bigint,recorded_requests bigint,last_request_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not coalesce(private.can_manage_is_motors_employees(), false) then
    raise exception 'employee management access required' using errcode = '42501';
  end if;
  return query
  select u.id,u.email::text,coalesce(r.role,'unassigned')::text,u.created_at,
    count(s.id)::bigint,count(s.id) filter(where s.status='pending')::bigint,
    count(s.id) filter(where s.status='recorded')::bigint,max(s.created_at)
  from auth.users u
  left join private.user_roles r on r.user_id=u.id
  left join public.expense_submissions s on s.submitted_by=u.id
  group by u.id,u.email,r.role,u.created_at
  order by case coalesce(r.role,'unassigned')
    when 'admin' then 0 when 'employee_manager' then 1 when 'user' then 2
    when 'suspended' then 3 else 4 end,u.created_at desc;
end;
$function$;

create or replace function public.admin_set_is_motors_user_status(target_user_id uuid,new_status text)
returns void language plpgsql security definer set search_path = ''
as $function$
declare previous_role text; is_admin boolean := coalesce(private.is_is_motors_admin(),false);
begin
  if not coalesce(private.can_manage_is_motors_employees(),false) then
    raise exception 'employee management access required' using errcode='42501';
  end if;
  if target_user_id is null or target_user_id=(select auth.uid()) then
    raise exception 'cannot change your own access' using errcode='22023';
  end if;
  if new_status is null or new_status not in ('user','suspended') then
    raise exception 'status must be user or suspended' using errcode='22023';
  end if;
  if not exists(select 1 from auth.users u where u.id=target_user_id) then
    raise exception 'user not found' using errcode='P0002';
  end if;
  select r.role into previous_role from private.user_roles r where r.user_id=target_user_id for update;
  if previous_role in ('admin','employee_manager') then
    raise exception 'protected management role cannot be changed here' using errcode='42501';
  end if;
  if not is_admin and coalesce(previous_role,'unassigned') not in ('user','suspended') then
    raise exception 'employee managers can only manage regular employee accounts' using errcode='42501';
  end if;
  insert into private.user_roles(user_id,role) values(target_user_id,new_status)
  on conflict(user_id) do update set role=excluded.role;
  insert into public.audit_logs(user_id,event_type,entity_type,entity_id,description,before_data,after_data,created_by)
  values((select auth.uid()),'update','user_roles',target_user_id::text,
    case when new_status='suspended' then 'إيقاف وصول مستخدم' else 'إعادة تفعيل وصول مستخدم' end,
    jsonb_build_object('role',coalesce(previous_role,'unassigned')),
    jsonb_build_object('role',new_status),(select auth.uid()));
end;
$function$;

drop policy if exists "Employee managers can read expense submissions" on public.expense_submissions;
create policy "Employee managers can read expense submissions" on public.expense_submissions
  for select to authenticated using ((select private.is_is_motors_employee_manager()));
drop policy if exists "Employee managers can delete expense submissions" on public.expense_submissions;
create policy "Employee managers can delete expense submissions" on public.expense_submissions
  for delete to authenticated using ((select private.is_is_motors_employee_manager()));

create or replace function public.employee_manager_record_expense_request(target_request_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_manager uuid := (select auth.uid());
  v_owner uuid;
  v_request public.expense_submissions%rowtype;
  v_payload jsonb;
  v_expense jsonb;
begin
  if v_manager is null or not coalesce(private.is_is_motors_employee_manager(),false) then
    raise exception 'employee manager access required' using errcode='42501';
  end if;
  select * into v_request from public.expense_submissions where id=target_request_id for update;
  if not found then raise exception 'expense request not found' using errcode='P0002'; end if;
  if v_request.status<>'pending' then raise exception 'only pending requests can be approved' using errcode='22023'; end if;
  select r.user_id into v_owner from private.user_roles r where r.role='admin' order by r.user_id limit 1;
  if v_owner is null then raise exception 'system owner account not found' using errcode='P0002'; end if;
  select ar.payload into v_payload from public.app_records ar
    where ar.user_id=v_owner and ar.record_type='settings' and ar.record_key='main'
    order by ar.updated_at desc limit 1 for update;
  if v_payload is null then raise exception 'system data record not found' using errcode='P0002'; end if;
  if jsonb_typeof(coalesce(v_payload->'expenses','[]'::jsonb))<>'array' then
    raise exception 'expenses section is invalid' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_array_elements(coalesce(v_payload->'expenses','[]'::jsonb)) e where e->>'requestId'=target_request_id::text) then
    update public.expense_submissions set status='recorded' where id=target_request_id;
    return jsonb_build_object('ok',true,'already_recorded',true);
  end if;
  v_expense:=jsonb_build_object(
    'id','request_'||target_request_id::text,'requestId',target_request_id::text,
    'date',v_request.expense_date,'category','مستلزمات','description',v_request.description,
    'amount',v_request.amount,'paymentMethod','نقداً','recipient','',
    'notes','مصروف تم اعتماده من طلب موظف','submittedBy',v_request.submitted_by);
  update public.app_records set payload=jsonb_set(v_payload,'{expenses}',
    coalesce(v_payload->'expenses','[]'::jsonb)||jsonb_build_array(v_expense),true),
    updated_at=pg_catalog.now()
    where user_id=v_owner and record_type='settings' and record_key='main';
  update public.expense_submissions set status='recorded' where id=target_request_id;
  insert into public.audit_logs(user_id,event_type,entity_type,entity_id,description,after_data,created_by)
  values(v_owner,'update','expense_submissions',target_request_id::text,
    'اعتماد طلب مصروف موظف بواسطة مدير الموظفين',
    jsonb_build_object('request_id',target_request_id,'amount',v_request.amount,'submitted_by',v_request.submitted_by),v_manager);
  return jsonb_build_object('ok',true,'already_recorded',false);
end;
$function$;

grant execute on function public.admin_list_is_motors_users() to authenticated;
grant execute on function public.admin_set_is_motors_user_status(uuid,text) to authenticated;
grant execute on function public.employee_manager_record_expense_request(uuid) to authenticated;
