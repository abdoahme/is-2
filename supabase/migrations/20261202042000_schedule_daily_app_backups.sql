-- Schedule an application-level snapshot every day, even if no administrator signs in.
create extension if not exists pg_cron with schema pg_catalog;

grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

create or replace function private.create_daily_app_backups()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_record record;
  v_payload jsonb;
  v_backup_id uuid;
  v_created integer := 0;
  v_label text;
begin
  v_label := 'نسخة تلقائية يومية ' || to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD');

  for v_record in
    select ar.id, ar.user_id, ar.payload
    from public.app_records ar
    where ar.record_type = 'settings'
      and ar.record_key = 'main'
    order by ar.user_id
  loop
    if exists (
      select 1
      from public.app_backups b
      where b.user_id = v_record.user_id
        and b.backup_type = 'daily'
        and b.created_at >= date_trunc('day', now())
        and b.created_at < date_trunc('day', now()) + interval '1 day'
    ) then
      continue;
    end if;

    v_payload := jsonb_build_object(
      'state', v_record.payload,
      'financialTransactions', coalesce((
        select jsonb_agg(to_jsonb(ft) order by ft.transaction_date, ft.created_at)
        from public.financial_transactions ft
        where ft.user_id = v_record.user_id
      ), '[]'::jsonb),
      'cashReconciliations', coalesce((
        select jsonb_agg(to_jsonb(cr) order by cr.reconciliation_date)
        from public.cash_reconciliations cr
        where cr.user_id = v_record.user_id
      ), '[]'::jsonb)
    );

    insert into public.app_backups(user_id, backup_type, label, payload, created_by)
    values (v_record.user_id, 'daily', v_label, v_payload, v_record.user_id)
    returning id into v_backup_id;

    insert into public.audit_logs(
      user_id, event_type, entity_type, entity_id, description, after_data, created_by
    )
    values (
      v_record.user_id, 'backup', 'app_backups', v_backup_id::text,
      'إنشاء نسخة احتياطية يومية مجدولة تلقائيًا',
      jsonb_build_object('backup_type', 'daily', 'label', v_label),
      v_record.user_id
    );

    v_created := v_created + 1;
  end loop;

  return v_created;
end;
$function$;

revoke all on function private.create_daily_app_backups() from public, anon, authenticated;

do $schedule$
declare
  v_job_id bigint;
begin
  for v_job_id in
    select jobid from cron.job where jobname = 'is-motors-daily-backup'
  loop
    perform cron.unschedule(v_job_id);
  end loop;

  perform cron.schedule(
    'is-motors-daily-backup',
    '5 0 * * *',
    'select private.create_daily_app_backups();'
  );
end;
$schedule$;
