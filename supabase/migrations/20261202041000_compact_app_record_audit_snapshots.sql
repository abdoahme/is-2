-- Keep the application audit log compact while retaining full deleted-row snapshots.
-- Item-level edits are already captured by writeStateAudit in the application.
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
      'payload_md5', md5(new.payload::text),
      'payload_bytes', octet_length(new.payload::text),
      'payload_keys', (select coalesce(jsonb_agg(k.key order by k.key), '[]'::jsonb) from jsonb_object_keys(new.payload) as k(key))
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
      'payload_md5', md5(old.payload::text),
      'payload_bytes', octet_length(old.payload::text),
      'payload_keys', (select coalesce(jsonb_agg(k.key order by k.key), '[]'::jsonb) from jsonb_object_keys(old.payload) as k(key))
    );
    v_after := jsonb_build_object(
      'record_type', new.record_type,
      'record_key', new.record_key,
      'payload_md5', md5(new.payload::text),
      'payload_bytes', octet_length(new.payload::text),
      'payload_keys', (select coalesce(jsonb_agg(k.key order by k.key), '[]'::jsonb) from jsonb_object_keys(new.payload) as k(key))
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
      when 'update' then 'تعديل بيانات النظام — تم تسجيل بصمة التغيير'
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
