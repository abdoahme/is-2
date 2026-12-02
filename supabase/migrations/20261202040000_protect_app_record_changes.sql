-- IS Motors: protect application state and make edits auditable.
-- This is additive: no business records are changed by this migration.

-- Prevent direct row-level deletion/truncation by normal browser sessions.
-- The application edits JSON state in-place; reset/maintenance RPCs remain privileged.
revoke delete, truncate on table public.app_records from anon, authenticated;
revoke update, delete, truncate on table public.audit_logs from anon, authenticated;
revoke update, delete, truncate on table public.app_backups from anon, authenticated;

create or replace function private.audit_app_record_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid;
  v_event text;
  v_entity_id text;
  v_before jsonb;
  v_after jsonb;
begin
  v_user_id := coalesce(new.user_id, old.user_id);
  v_entity_id := coalesce(new.record_type, old.record_type) || ':' ||
                 coalesce(new.record_key, old.record_key) || ':' ||
                 coalesce(new.id, old.id)::text;

  if tg_op = 'INSERT' then
    v_event := 'create';
    v_after := jsonb_build_object(
      'record_type', new.record_type,
      'record_key', new.record_key,
      'payload', new.payload
    );
  elsif tg_op = 'UPDATE' then
    if old.payload is not distinct from new.payload
       and old.record_type is not distinct from new.record_type
       and old.record_key is not distinct from new.record_key then
      return new;
    end if;
    v_event := 'update';
    v_before := jsonb_build_object(
      'record_type', old.record_type,
      'record_key', old.record_key,
      'payload', old.payload
    );
    v_after := jsonb_build_object(
      'record_type', new.record_type,
      'record_key', new.record_key,
      'payload', new.payload
    );
  elsif tg_op = 'DELETE' then
    v_event := 'delete';
    v_before := jsonb_build_object(
      'record_type', old.record_type,
      'record_key', old.record_key,
      'payload', old.payload
    );
  end if;

  insert into public.audit_logs(
    user_id, event_type, entity_type, entity_id, description,
    before_data, after_data, created_by
  )
  values (
    v_user_id, v_event, 'app_records', v_entity_id,
    case v_event
      when 'create' then 'إنشاء سجل بيانات للنظام'
      when 'update' then 'تعديل بيانات النظام — تم حفظ النسخة السابقة والجديدة'
      else 'حذف سجل بيانات النظام — تم حفظ نسخة الاستعادة'
    end,
    v_before, v_after, coalesce(auth.uid(), v_user_id)
  );

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$function$;

revoke all on function private.audit_app_record_change() from public, anon, authenticated;

drop trigger if exists audit_app_records_change on public.app_records;
create trigger audit_app_records_change
after insert or update or delete on public.app_records
for each row execute function private.audit_app_record_change();

-- Keep the audit and backup ledgers append-only for authenticated browser users.
