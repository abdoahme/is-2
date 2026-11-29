-- Isolated attendance and private customer identity records for the designated employee account.
create or replace function private.is_is_motors_designated_employee()
returns boolean language sql stable security definer set search_path = ''
as $$
  select (select auth.uid()) = 'abaf32f3-2bd3-4e93-94c4-48645a00e089'::uuid
     and exists (select 1 from private.user_roles r where r.user_id=(select auth.uid()) and r.role='employee_manager');
$$;
revoke all on function private.is_is_motors_designated_employee() from public, anon;
grant execute on function private.is_is_motors_designated_employee() to authenticated;

create table if not exists public.employee_attendance (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  attendance_date date not null,
  clock_in_at timestamptz not null default now(),
  clock_out_at timestamptz,
  created_at timestamptz not null default now(),
  constraint employee_attendance_one_per_day unique(user_id,attendance_date),
  constraint employee_attendance_clock_order check(clock_out_at is null or clock_out_at>=clock_in_at)
);
alter table public.employee_attendance enable row level security;
revoke all on public.employee_attendance from anon, authenticated;
grant select on public.employee_attendance to authenticated;
drop policy if exists "Designated employee reads own attendance" on public.employee_attendance;
create policy "Designated employee reads own attendance" on public.employee_attendance
for select to authenticated using(user_id=(select auth.uid()) and (select private.is_is_motors_designated_employee()));

create table if not exists public.employee_customer_records (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  full_name text not null check(char_length(trim(full_name)) between 2 and 160),
  phone text not null check(char_length(trim(phone)) between 6 and 30),
  id_image_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_customer_image_path_check check(id_image_path is null or id_image_path like user_id::text || '/%')
);
create index if not exists employee_customer_records_user_created_idx on public.employee_customer_records(user_id,created_at desc);
alter table public.employee_customer_records enable row level security;
revoke all on public.employee_customer_records from anon, authenticated;
grant select,insert,update,delete on public.employee_customer_records to authenticated;
drop policy if exists "Designated employee manages own customer records" on public.employee_customer_records;
create policy "Designated employee manages own customer records" on public.employee_customer_records
for all to authenticated
using(user_id=(select auth.uid()) and (select private.is_is_motors_designated_employee()))
with check(user_id=(select auth.uid()) and (select private.is_is_motors_designated_employee()));

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('employee-id-documents','employee-id-documents',false,10485760,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=10485760,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists "Designated employee manages private ID scans" on storage.objects;
create policy "Designated employee manages private ID scans" on storage.objects
for all to authenticated
using(bucket_id='employee-id-documents' and (select private.is_is_motors_designated_employee()) and (storage.foldername(name))[1]=(select auth.uid())::text)
with check(bucket_id='employee-id-documents' and (select private.is_is_motors_designated_employee()) and (storage.foldername(name))[1]=(select auth.uid())::text);

create or replace function public.employee_clock_in()
returns public.employee_attendance language plpgsql security definer set search_path=''
as $$
declare v_row public.employee_attendance;
begin
 if not coalesce(private.is_is_motors_designated_employee(),false) then raise exception 'designated employee access required' using errcode='42501'; end if;
 insert into public.employee_attendance(user_id,attendance_date,clock_in_at)
 values((select auth.uid()),(pg_catalog.now() at time zone 'Africa/Cairo')::date,pg_catalog.now()) returning * into v_row;
 return v_row;
exception when unique_violation then raise exception 'تم تسجيل الحضور لهذا اليوم بالفعل' using errcode='23505';
end; $$;
create or replace function public.employee_clock_out()
returns public.employee_attendance language plpgsql security definer set search_path=''
as $$
declare v_row public.employee_attendance;
begin
 if not coalesce(private.is_is_motors_designated_employee(),false) then raise exception 'designated employee access required' using errcode='42501'; end if;
 update public.employee_attendance set clock_out_at=pg_catalog.now()
 where user_id=(select auth.uid()) and attendance_date=(pg_catalog.now() at time zone 'Africa/Cairo')::date and clock_out_at is null
 returning * into v_row;
 if not found then raise exception 'لا يوجد تسجيل حضور مفتوح لهذا اليوم' using errcode='P0002'; end if;
 return v_row;
end; $$;
revoke all on function public.employee_clock_in() from public,anon;
revoke all on function public.employee_clock_out() from public,anon;
grant execute on function public.employee_clock_in() to authenticated;
grant execute on function public.employee_clock_out() to authenticated;
