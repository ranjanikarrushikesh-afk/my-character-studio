-- Parlour Saathi / Dev only
-- Migration 06: owner settings, owner dashboard reads, profile, services, customers and publishing.
-- Adds RPC contracts only. Does not change existing rows, table grants, RLS policies or Storage.
begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
declare missing text[];
begin
  select array_agg(x.col order by x.col) into missing
  from (values
    ('parlours.id'),('parlours.organization_id'),('parlours.status'),('parlours.name'),('parlours.phone'),
    ('parlours.address'),('parlours.area'),('parlours.city'),('parlours.state'),('parlours.pincode'),
    ('parlours.latitude'),('parlours.longitude'),('parlours.whatsapp_number'),('parlours.default_duration'),
    ('parlours.auto_generate_slots'),('parlours.slots'),('parlours.logo_url'),
    ('organizations.id'),('organizations.status'),
    ('profiles.id'),('profiles.full_name'),('profiles.phone'),('profiles.created_at'),
    ('business_hours.id'),('business_hours.parlour_id'),('business_hours.day_of_week'),('business_hours.is_open'),
    ('business_hours.opening_time'),('business_hours.closing_time'),('business_hours.break_start'),('business_hours.break_end'),
    ('services.id'),('services.parlour_id'),('services.name'),('services.description'),('services.price'),
    ('services.duration_minutes'),('services.is_active'),('services.created_at'),('customers.id'),('customers.parlour_id'),
    ('customers.user_id'),('customers.name'),('customers.phone'),('customers.created_at'),
    ('appointments.id'),('appointments.parlour_id'),('appointments.customer_id'),('appointments.customer_user_id'),
    ('appointments.appointment_date'),('appointments.start_time'),('appointments.end_time'),
    ('appointments.total_amount'),('appointments.status'),('appointments.notes'),
    ('appointment_services.id'),('appointment_services.appointment_id'),('appointment_services.service_id'),
    ('appointment_services.service_price'),('appointment_services.duration_minutes')
  ) x(col)
  where not exists (
    select 1 from information_schema.columns c
    where c.table_schema='public' and c.table_name=split_part(x.col,'.',1)
      and c.column_name=split_part(x.col,'.',2)
  );
  if coalesce(array_length(missing,1),0)>0 then
    raise exception 'Migration 06 preflight failed; missing audited columns: %', array_to_string(missing,', ');
  end if;
  if to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 06 preflight failed; authorization helpers missing.';
  end if;
end
$preflight$;

create or replace function public.get_my_profile()
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid := auth.uid(); v jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select to_jsonb(p) into v from public.profiles p where p.id=v_uid;
  return coalesce(v,'null'::jsonb);
end $$;

create or replace function public.save_my_profile(p_full_name text,p_phone text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid := auth.uid(); v_name text := btrim(coalesce(p_full_name,'')); v_phone text;
        v jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  v_phone := regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if length(v_name)<1 or length(v_name)>120 then raise exception 'Enter a valid name (1–120 characters).'; end if;
  if v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a valid 10-digit Indian mobile number.'; end if;
  insert into public.profiles(id,full_name,phone) values(v_uid,v_name,v_phone)
  on conflict(id) do update set full_name=excluded.full_name, phone=excluded.phone
  returning jsonb_build_object('id',id,'full_name',full_name,'phone',phone,'created_at',created_at) into v;
  return v;
end $$;

create or replace function public.save_owner_parlour_settings(
  p_parlour_id uuid,p_settings jsonb,p_dirty_fields text[],p_business_hours jsonb default null
)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare
  v_uid uuid := auth.uid(); v_org uuid; v_status text; v_dirty text[] := coalesce(p_dirty_fields,array[]::text[]);
  v_hours_count int; v_day jsonb; v_day_idx int; v_open boolean; v_ot time; v_ct time; v_bs time; v_be time;
  v_profile_name text; v_profile_phone text; v_updated int := 0; v_hours_written int := 0;
  v_allowed constant text[] := array['parlourName','contactNumber','whatsappNumber','address','area','city','state','pincode','latitude','longitude','defaultDuration','autoGenerateSlots','slots','logoUrl','ownerName'];
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  if p_parlour_id is null or jsonb_typeof(coalesce(p_settings,'{}'::jsonb))<>'object' then
    raise exception 'Invalid settings request.';
  end if;
  if exists(select 1 from unnest(v_dirty) k where not (k=any(v_allowed || array['openingHours','closingHours','breakStart','breakEnd','weeklyHolidays']))) then
    raise exception 'Settings request contains an unsupported field.';
  end if;
  select p.organization_id,p.status into v_org,v_status
  from public.parlours p
  join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=p_parlour_id and p.status<>'suspended'
  for update of p;
  if not found then raise exception 'Parlour or its organization is unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an organization owner/admin or branch owner can change parlour settings.';
  end if;

  if 'parlourName'=any(v_dirty) and (length(btrim(coalesce(p_settings->>'parlourName','')))<2 or length(btrim(p_settings->>'parlourName'))>120) then
    raise exception 'Parlour name must contain 2–120 characters.';
  end if;
  if 'ownerName'=any(v_dirty) and length(btrim(coalesce(p_settings->>'ownerName','')))>120 then
    raise exception 'Owner name must not exceed 120 characters.';
  end if;
  if 'pincode'=any(v_dirty) and coalesce(btrim(p_settings->>'pincode'),'')<>'' and btrim(p_settings->>'pincode') !~ '^[0-9]{6}
  if 'contactNumber'=any(v_dirty) and regexp_replace(coalesce(p_settings->>'contactNumber',''),'[^0-9]','','g') !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid 10-digit parlour contact number.';
  end if;
  if 'whatsappNumber'=any(v_dirty) and coalesce(p_settings->>'whatsappNumber','')<>'' and regexp_replace(p_settings->>'whatsappNumber','[^0-9]','','g') !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid 10-digit WhatsApp number.';
  end if;
  if 'defaultDuration'=any(v_dirty) and coalesce((p_settings->>'defaultDuration')::int,0) not between 15 and 720 then
    raise exception 'Default duration must be between 15 and 720 minutes.';
  end if;
  if 'latitude'=any(v_dirty) and p_settings->>'latitude' is not null and (p_settings->>'latitude')::numeric not between -90 and 90 then
    raise exception 'Invalid latitude.';
  end if;
  if 'longitude'=any(v_dirty) and p_settings->>'longitude' is not null and (p_settings->>'longitude')::numeric not between -180 and 180 then
    raise exception 'Invalid longitude.';
  end if;
  if 'slots'=any(v_dirty) and jsonb_typeof(p_settings->'slots') is distinct from 'array' then
    raise exception 'Booking slots must be a JSON array.';
  end if;
  if 'slots'=any(v_dirty) and jsonb_array_length(p_settings->'slots')>96 then
    raise exception 'Booking slots may contain at most 96 entries.';
  end if;
  if 'slots'=any(v_dirty) and exists(select 1 from jsonb_array_elements(p_settings->'slots') as item(slot) where jsonb_typeof(item.slot)<>'string' or length(item.slot#>>'{}')>24) then
    raise exception 'Each booking slot must be a text label of at most 24 characters.';
  end if;
  if 'logoUrl'=any(v_dirty) and nullif(p_settings->>'logoUrl','') is not null
     and (p_settings->>'logoUrl') not like '%/storage/v1/object/public/parlour-logos/'||p_parlour_id::text||'/logo-%' then
    raise exception 'Logo URL must point to this branch''s approved public logo path.';
  end if;

  update public.parlours p set
    name=case when 'parlourName'=any(v_dirty) then btrim(p_settings->>'parlourName') else p.name end,
    phone=case when 'contactNumber'=any(v_dirty) then regexp_replace(p_settings->>'contactNumber','[^0-9]','','g') else p.phone end,
    whatsapp_number=case when 'whatsappNumber'=any(v_dirty) then nullif(regexp_replace(coalesce(p_settings->>'whatsappNumber',''),'[^0-9]','','g'),'') else p.whatsapp_number end,
    address=case when 'address'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'address','')),'') else p.address end,
    area=case when 'area'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'area','')),'') else p.area end,
    city=case when 'city'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'city','')),'') else p.city end,
    state=case when 'state'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'state','')),'') else p.state end,
    pincode=case when 'pincode'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'pincode','')),'') else p.pincode end,
    latitude=case when 'latitude'=any(v_dirty) then nullif(p_settings->>'latitude','')::numeric else p.latitude end,
    longitude=case when 'longitude'=any(v_dirty) then nullif(p_settings->>'longitude','')::numeric else p.longitude end,
    default_duration=case when 'defaultDuration'=any(v_dirty) then (p_settings->>'defaultDuration')::int else p.default_duration end,
    auto_generate_slots=case when 'autoGenerateSlots'=any(v_dirty) then (p_settings->>'autoGenerateSlots')::boolean else p.auto_generate_slots end,
    slots=case when 'slots'=any(v_dirty) then p_settings->'slots' else p.slots end,
    logo_url=case when 'logoUrl'=any(v_dirty) then nullif(p_settings->>'logoUrl','') else p.logo_url end
  where p.id=p_parlour_id;
  get diagnostics v_updated=row_count;

  if 'ownerName'=any(v_dirty) or 'contactNumber'=any(v_dirty) then
    select full_name,phone into v_profile_name,v_profile_phone from public.profiles where id=v_uid;
    v_profile_name := case when 'ownerName'=any(v_dirty) then btrim(coalesce(p_settings->>'ownerName','')) else v_profile_name end;
    v_profile_phone := case when 'contactNumber'=any(v_dirty) then regexp_replace(coalesce(p_settings->>'contactNumber',''),'[^0-9]','','g') else v_profile_phone end;
    if coalesce(v_profile_name,'')<>'' then
      insert into public.profiles(id,full_name,phone) values(v_uid,v_profile_name,v_profile_phone)
      on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone;
    end if;
  end if;

  if v_dirty && array['openingHours','closingHours','breakStart','breakEnd','weeklyHolidays']::text[] then
    if jsonb_typeof(p_business_hours) is distinct from 'array' then
      raise exception 'Business hours update must be a JSON array.';
    end if;
    if jsonb_array_length(p_business_hours)<>7 then
      raise exception 'Business hours update must contain exactly seven weekdays.';
    end if;
    if (select count(distinct (d.day->>'day_of_week')::int) from jsonb_array_elements(p_business_hours) as d(day))<>7
       or exists(select 1 from jsonb_array_elements(p_business_hours) as d(day) where (d.day->>'day_of_week')::int not between 0 and 6) then
      raise exception 'Business hours must contain each weekday exactly once (0–6).';
    end if;
    for v_day in select d.day from jsonb_array_elements(p_business_hours) as d(day)
    loop
      v_day_idx := (v_day->>'day_of_week')::int;
      v_open := coalesce((v_day->>'is_open')::boolean,false);
      v_ot := nullif(v_day->>'opening_time','')::time;
      v_ct := nullif(v_day->>'closing_time','')::time;
      v_bs := nullif(v_day->>'break_start','')::time;
      v_be := nullif(v_day->>'break_end','')::time;
      if v_open and (v_ot is null or v_ct is null or v_ct<=v_ot) then
        raise exception 'Invalid opening/closing times for weekday %.',v_day_idx;
      end if;
      if (v_bs is null) <> (v_be is null) or (v_bs is not null and (v_be<=v_bs or v_bs<v_ot or v_be>v_ct)) then
        raise exception 'Invalid break times for weekday %.',v_day_idx;
      end if;
    end loop;
    insert into public.business_hours(parlour_id,day_of_week,is_open,opening_time,closing_time,break_start,break_end)
    select p_parlour_id,(d.day->>'day_of_week')::int,(d.day->>'is_open')::boolean,
      nullif(d.day->>'opening_time','')::time,nullif(d.day->>'closing_time','')::time,
      nullif(d.day->>'break_start','')::time,nullif(d.day->>'break_end','')::time
    from jsonb_array_elements(p_business_hours) as d(day)
    on conflict(parlour_id,day_of_week) do update set
      is_open=excluded.is_open,opening_time=excluded.opening_time,closing_time=excluded.closing_time,
      break_start=excluded.break_start,break_end=excluded.break_end;
    get diagnostics v_hours_written=row_count;
  end if;

  return jsonb_build_object('ok',true,'parlour_id',p_parlour_id,'updated_fields',v_dirty,
    'parlour_rows',v_updated,'business_hours_rows',v_hours_written);
end $$;

create or replace function public.get_owner_parlour_data(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_out jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select organization_id into v_org from public.parlours
  where id=p_parlour_id and status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour not found or unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager','receptionist']::text[])) then
    raise exception 'You do not have permission to view this parlour.';
  end if;
  select jsonb_build_object(
    'parlour',(select to_jsonb(p) from public.parlours p where p.id=p_parlour_id),
    'businessHours',coalesce((select jsonb_agg(to_jsonb(h) order by h.day_of_week) from public.business_hours h where h.parlour_id=p_parlour_id),'[]'::jsonb),
    'services',coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at,s.id) from public.services s where s.parlour_id=p_parlour_id),'[]'::jsonb),
    'customers',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.customers c where c.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointments',coalesce((select jsonb_agg(to_jsonb(a) order by a.appointment_date desc,a.start_time) from public.appointments a where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointmentServices',coalesce((select jsonb_agg(to_jsonb(x)) from public.appointment_services x join public.appointments a on a.id=x.appointment_id where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'loaded',jsonb_build_object('parlour',true,'businessHours',true,'services',true,'customers',true,'appointments',true,'appointmentServices',true),
    'errors',jsonb_build_object()
  ) into v_out;
  return v_out;
end $$;

create or replace function public.save_owner_service(
  p_parlour_id uuid,p_service_id uuid,p_name text,p_description text,p_price numeric,p_duration_minutes int,p_is_active boolean
)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_row public.services%rowtype;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to manage services.';
  end if;
  if p_service_id is null or length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>100
     or coalesce(p_price,-1)<0 or p_price>1000000 or coalesce(p_duration_minutes,0) not between 5 and 720 then
    raise exception 'Invalid service name, price or duration.';
  end if;
  if exists(select 1 from public.services s where s.id=p_service_id and s.parlour_id<>p_parlour_id) then
    raise exception 'Service ID belongs to another branch.';
  end if;
  insert into public.services(id,parlour_id,name,description,price,duration_minutes,is_active)
  values(p_service_id,p_parlour_id,btrim(p_name),nullif(btrim(coalesce(p_description,'')),''),p_price,p_duration_minutes,coalesce(p_is_active,true))
  on conflict(id) do update set name=excluded.name,description=excluded.description,price=excluded.price,
    duration_minutes=excluded.duration_minutes,is_active=excluded.is_active
  where services.parlour_id=excluded.parlour_id
  returning * into v_row;
  if v_row.id is null then raise exception 'Service save could not be confirmed.'; end if;
  return to_jsonb(v_row);
end $$;

create or replace function public.delete_owner_service(p_parlour_id uuid,p_service_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_used boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to manage services.';
  end if;
  perform 1 from public.services where id=p_service_id and parlour_id=p_parlour_id for update;
  if not found then raise exception 'Service not found in this branch.'; end if;
  select exists(select 1 from public.appointment_services x where x.service_id=p_service_id) into v_used;
  if v_used then
    update public.services set is_active=false where id=p_service_id and parlour_id=p_parlour_id;
    return jsonb_build_object('deactivated',true,'deleted',false);
  end if;
  delete from public.services where id=p_service_id and parlour_id=p_parlour_id;
  return jsonb_build_object('deactivated',false,'deleted',true);
end $$;

create or replace function public.upsert_branch_customer(p_parlour_id uuid,p_name text,p_phone text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_phone text; v_row public.customers%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager','receptionist']::text[])) then
    raise exception 'You do not have permission to manage customers.';
  end if;
  v_phone:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>120 or v_phone !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid customer name and 10-digit Indian mobile number.';
  end if;
  insert into public.customers(parlour_id,name,phone) values(p_parlour_id,btrim(p_name),v_phone)
  on conflict(parlour_id,phone) do update set name=excluded.name
  returning * into v_row;
  return to_jsonb(v_row);
end $$;

create or replace function public.get_owner_publish_readiness(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_p public.parlours%rowtype; v_missing text[]:=array[]::text[];
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.* into v_p from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_p.organization_id is null then raise exception 'Parlour unavailable.'; end if;
  v_org:=v_p.organization_id;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an owner can check publishing readiness.';
  end if;
  if length(btrim(coalesce(v_p.name,'')))<2 then v_missing:=array_append(v_missing,'Add the parlour name (Settings).'); end if;
  if coalesce(v_p.phone,'') !~ '^[6-9][0-9]{9}$' then v_missing:=array_append(v_missing,'Add a valid 10-digit contact number (Settings).'); end if;
  if length(btrim(coalesce(v_p.address,'')))=0 then v_missing:=array_append(v_missing,'Add the parlour address (Settings).'); end if;
  if length(btrim(coalesce(v_p.city,'')))=0 then v_missing:=array_append(v_missing,'Add the city (Settings).'); end if;
  if not exists(select 1 from public.services s where s.parlour_id=p_parlour_id and s.is_active and length(btrim(s.name))>0) then
    v_missing:=array_append(v_missing,'Add at least one active service (Services tab).');
  end if;
  if not exists(select 1 from public.business_hours h where h.parlour_id=p_parlour_id and h.is_open
      and h.opening_time is not null and h.closing_time>h.opening_time) then
    v_missing:=array_append(v_missing,'Set business hours with at least one open day (Settings).');
  end if;
  if exists(select 1 from public.business_hours h where h.parlour_id=p_parlour_id and h.is_open
      and (h.opening_time is null or h.closing_time is null or h.closing_time<=h.opening_time
        or ((h.break_start is null)<>(h.break_end is null))
        or (h.break_start is not null and (h.break_end<=h.break_start or h.break_start<h.opening_time or h.break_end>h.closing_time)))) then
    v_missing:=array_append(v_missing,'Fix opening, closing or break times in Settings.');
  end if;
  return jsonb_build_object('status',v_p.status,'missing',to_jsonb(v_missing));
end $$;

create or replace function public.publish_owner_parlour(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_p public.parlours%rowtype; v_ready jsonb; v_missing jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select * into v_p from public.parlours where id=p_parlour_id for update;
  if not found or v_p.organization_id is null then raise exception 'Parlour unavailable.'; end if;
  v_org:=v_p.organization_id;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an owner can publish this parlour.';
  end if;
  if v_p.status='published' then return jsonb_build_object('ok',true,'status','published','missing','[]'::jsonb); end if;
  if v_p.status<>'draft' then raise exception 'Only a draft parlour can be published.'; end if;
  v_ready:=public.get_owner_publish_readiness(p_parlour_id);
  v_missing:=v_ready->'missing';
  if jsonb_array_length(v_missing)>0 then return jsonb_build_object('ok',false,'status',v_p.status,'missing',v_missing); end if;
  update public.parlours set status='published' where id=p_parlour_id and status='draft';
  return jsonb_build_object('ok',true,'status','published','missing','[]'::jsonb);
end $$;

-- Tight, explicit RPC ACLs. No table grants or RLS policy changes in this migration.
revoke all on function public.get_my_profile() from public,anon;
revoke all on function public.save_my_profile(text,text) from public,anon;
revoke all on function public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb) from public,anon;
revoke all on function public.get_owner_parlour_data(uuid) from public,anon;
revoke all on function public.save_owner_service(uuid,uuid,text,text,numeric,int,boolean) from public,anon;
revoke all on function public.delete_owner_service(uuid,uuid) from public,anon;
revoke all on function public.upsert_branch_customer(uuid,text,text) from public,anon;
revoke all on function public.get_owner_publish_readiness(uuid) from public,anon;
revoke all on function public.publish_owner_parlour(uuid) from public,anon;
grant execute on function public.get_my_profile() to authenticated;
grant execute on function public.save_my_profile(text,text) to authenticated;
grant execute on function public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb) to authenticated;
grant execute on function public.get_owner_parlour_data(uuid) to authenticated;
grant execute on function public.save_owner_service(uuid,uuid,text,text,numeric,int,boolean) to authenticated;
grant execute on function public.delete_owner_service(uuid,uuid) to authenticated;
grant execute on function public.upsert_branch_customer(uuid,text,text) to authenticated;
grant execute on function public.get_owner_publish_readiness(uuid) to authenticated;
grant execute on function public.publish_owner_parlour(uuid) to authenticated;

do $verify$
declare v_count int; v_bad int;
begin
  select count(*) into v_count from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname=any(array['get_my_profile','save_my_profile','save_owner_parlour_settings','get_owner_parlour_data','save_owner_service','delete_owner_service','upsert_branch_customer','get_owner_publish_readiness','publish_owner_parlour']);
  if v_count<>9 then raise exception 'Migration 06 verification failed: expected 9 functions, found %.',v_count; end if;
  select count(*) into v_bad from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname=any(array['get_my_profile','save_my_profile','save_owner_parlour_settings','get_owner_parlour_data','save_owner_service','delete_owner_service','upsert_branch_customer','get_owner_publish_readiness','publish_owner_parlour'])
    and (not p.prosecdef or not ('search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[])))
      or has_function_privilege('anon',p.oid,'EXECUTE')
      or exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
      or not has_function_privilege('authenticated',p.oid,'EXECUTE'));
  if v_bad<>0 then raise exception 'Migration 06 verification failed: % function ACL/security mismatches.',v_bad; end if;
end $verify$;

select jsonb_build_object(
 'migration','06_owner_operations_rpc',
 'database',current_database(),
 'functions',jsonb_build_array(
  'get_my_profile()','save_my_profile(text,text)','save_owner_parlour_settings(uuid,jsonb,text[],jsonb)',
  'get_owner_parlour_data(uuid)','save_owner_service(uuid,uuid,text,text,numeric,integer,boolean)',
  'delete_owner_service(uuid,uuid)','upsert_branch_customer(uuid,text,text)',
  'get_owner_publish_readiness(uuid)','publish_owner_parlour(uuid)'
 ),
 'security_definer',true,'fixed_search_path',true,'authenticated_execute',true,
 'anon_execute',false,'public_execute',false,
 'table_grants_changed',false,'table_policies_changed',false,'storage_changed',false,
 'existing_rows_changed',false
)::text as migration_06_verification;
commit;
 then
    raise exception 'Enter a valid 6-digit pincode.';
  end if;
  if 'address'=any(v_dirty) and length(btrim(coalesce(p_settings->>'address','')))>300 then
    raise exception 'Address must not exceed 300 characters.';
  end if;
  if 'contactNumber'=any(v_dirty) and regexp_replace(coalesce(p_settings->>'contactNumber',''),'[^0-9]','','g') !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid 10-digit parlour contact number.';
  end if;
  if 'whatsappNumber'=any(v_dirty) and coalesce(p_settings->>'whatsappNumber','')<>'' and regexp_replace(p_settings->>'whatsappNumber','[^0-9]','','g') !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid 10-digit WhatsApp number.';
  end if;
  if 'defaultDuration'=any(v_dirty) and coalesce((p_settings->>'defaultDuration')::int,0) not between 15 and 720 then
    raise exception 'Default duration must be between 15 and 720 minutes.';
  end if;
  if 'latitude'=any(v_dirty) and p_settings->>'latitude' is not null and (p_settings->>'latitude')::numeric not between -90 and 90 then
    raise exception 'Invalid latitude.';
  end if;
  if 'longitude'=any(v_dirty) and p_settings->>'longitude' is not null and (p_settings->>'longitude')::numeric not between -180 and 180 then
    raise exception 'Invalid longitude.';
  end if;
  if 'slots'=any(v_dirty) and (jsonb_typeof(p_settings->'slots')<>'array' or jsonb_array_length(p_settings->'slots')>96) then
    raise exception 'Booking slots must be a valid array of at most 96 entries.';
  end if;

  update public.parlours p set
    name=case when 'parlourName'=any(v_dirty) then btrim(p_settings->>'parlourName') else p.name end,
    phone=case when 'contactNumber'=any(v_dirty) then regexp_replace(p_settings->>'contactNumber','[^0-9]','','g') else p.phone end,
    whatsapp_number=case when 'whatsappNumber'=any(v_dirty) then nullif(regexp_replace(coalesce(p_settings->>'whatsappNumber',''),'[^0-9]','','g'),'') else p.whatsapp_number end,
    address=case when 'address'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'address','')),'') else p.address end,
    area=case when 'area'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'area','')),'') else p.area end,
    city=case when 'city'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'city','')),'') else p.city end,
    state=case when 'state'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'state','')),'') else p.state end,
    pincode=case when 'pincode'=any(v_dirty) then nullif(btrim(coalesce(p_settings->>'pincode','')),'') else p.pincode end,
    latitude=case when 'latitude'=any(v_dirty) then nullif(p_settings->>'latitude','')::numeric else p.latitude end,
    longitude=case when 'longitude'=any(v_dirty) then nullif(p_settings->>'longitude','')::numeric else p.longitude end,
    default_duration=case when 'defaultDuration'=any(v_dirty) then (p_settings->>'defaultDuration')::int else p.default_duration end,
    auto_generate_slots=case when 'autoGenerateSlots'=any(v_dirty) then (p_settings->>'autoGenerateSlots')::boolean else p.auto_generate_slots end,
    slots=case when 'slots'=any(v_dirty) then p_settings->'slots' else p.slots end,
    logo_url=case when 'logoUrl'=any(v_dirty) then nullif(p_settings->>'logoUrl','') else p.logo_url end
  where p.id=p_parlour_id;
  get diagnostics v_updated=row_count;

  if 'ownerName'=any(v_dirty) or 'contactNumber'=any(v_dirty) then
    select full_name,phone into v_profile_name,v_profile_phone from public.profiles where id=v_uid;
    v_profile_name := case when 'ownerName'=any(v_dirty) then btrim(coalesce(p_settings->>'ownerName','')) else v_profile_name end;
    v_profile_phone := case when 'contactNumber'=any(v_dirty) then regexp_replace(coalesce(p_settings->>'contactNumber',''),'[^0-9]','','g') else v_profile_phone end;
    if coalesce(v_profile_name,'')<>'' then
      insert into public.profiles(id,full_name,phone) values(v_uid,v_profile_name,v_profile_phone)
      on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone;
    end if;
  end if;

  if v_dirty && array['openingHours','closingHours','breakStart','breakEnd','weeklyHolidays']::text[] then
    if jsonb_typeof(p_business_hours)<>'array' or jsonb_array_length(p_business_hours)<>7 then
      raise exception 'Business hours update must contain exactly seven weekdays.';
    end if;
    if (select count(distinct (x->>'day_of_week')::int) from jsonb_array_elements(p_business_hours) x)<>7
       or exists(select 1 from jsonb_array_elements(p_business_hours) x where (x->>'day_of_week')::int not between 0 and 6) then
      raise exception 'Business hours must contain each weekday exactly once (0–6).';
    end if;
    for v_day in select value from jsonb_array_elements(p_business_hours)
    loop
      v_day_idx := (v_day->>'day_of_week')::int;
      v_open := coalesce((v_day->>'is_open')::boolean,false);
      v_ot := nullif(v_day->>'opening_time','')::time;
      v_ct := nullif(v_day->>'closing_time','')::time;
      v_bs := nullif(v_day->>'break_start','')::time;
      v_be := nullif(v_day->>'break_end','')::time;
      if v_open and (v_ot is null or v_ct is null or v_ct<=v_ot) then
        raise exception 'Invalid opening/closing times for weekday %.',v_day_idx;
      end if;
      if (v_bs is null) <> (v_be is null) or (v_bs is not null and (v_be<=v_bs or v_bs<v_ot or v_be>v_ct)) then
        raise exception 'Invalid break times for weekday %.',v_day_idx;
      end if;
    end loop;
    insert into public.business_hours(parlour_id,day_of_week,is_open,opening_time,closing_time,break_start,break_end)
    select p_parlour_id,(x->>'day_of_week')::int,(x->>'is_open')::boolean,
      nullif(x->>'opening_time','')::time,nullif(x->>'closing_time','')::time,
      nullif(x->>'break_start','')::time,nullif(x->>'break_end','')::time
    from jsonb_array_elements(p_business_hours) x
    on conflict(parlour_id,day_of_week) do update set
      is_open=excluded.is_open,opening_time=excluded.opening_time,closing_time=excluded.closing_time,
      break_start=excluded.break_start,break_end=excluded.break_end;
    get diagnostics v_hours_written=row_count;
  end if;

  return jsonb_build_object('ok',true,'parlour_id',p_parlour_id,'updated_fields',v_dirty,
    'parlour_rows',v_updated,'business_hours_rows',v_hours_written);
end $$;

create or replace function public.get_owner_parlour_data(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_out jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select organization_id into v_org from public.parlours
  where id=p_parlour_id and status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour not found or unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager','receptionist']::text[])) then
    raise exception 'You do not have permission to view this parlour.';
  end if;
  select jsonb_build_object(
    'parlour',(select to_jsonb(p) from public.parlours p where p.id=p_parlour_id),
    'businessHours',coalesce((select jsonb_agg(to_jsonb(h) order by h.day_of_week) from public.business_hours h where h.parlour_id=p_parlour_id),'[]'::jsonb),
    'services',coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at,s.id) from public.services s where s.parlour_id=p_parlour_id),'[]'::jsonb),
    'customers',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.customers c where c.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointments',coalesce((select jsonb_agg(to_jsonb(a) order by a.appointment_date desc,a.start_time) from public.appointments a where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointmentServices',coalesce((select jsonb_agg(to_jsonb(x)) from public.appointment_services x join public.appointments a on a.id=x.appointment_id where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'loaded',jsonb_build_object('parlour',true,'businessHours',true,'services',true,'customers',true,'appointments',true,'appointmentServices',true),
    'errors',jsonb_build_object()
  ) into v_out;
  return v_out;
end $$;

create or replace function public.save_owner_service(
  p_parlour_id uuid,p_service_id uuid,p_name text,p_description text,p_price numeric,p_duration_minutes int,p_is_active boolean
)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_row public.services%rowtype;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to manage services.';
  end if;
  if p_service_id is null or length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>100
     or coalesce(p_price,-1)<0 or p_price>1000000 or coalesce(p_duration_minutes,0) not between 5 and 720 then
    raise exception 'Invalid service name, price or duration.';
  end if;
  if exists(select 1 from public.services s where s.id=p_service_id and s.parlour_id<>p_parlour_id) then
    raise exception 'Service ID belongs to another branch.';
  end if;
  insert into public.services(id,parlour_id,name,description,price,duration_minutes,is_active)
  values(p_service_id,p_parlour_id,btrim(p_name),nullif(btrim(coalesce(p_description,'')),''),p_price,p_duration_minutes,coalesce(p_is_active,true))
  on conflict(id) do update set name=excluded.name,description=excluded.description,price=excluded.price,
    duration_minutes=excluded.duration_minutes,is_active=excluded.is_active
  where services.parlour_id=excluded.parlour_id
  returning * into v_row;
  if v_row.id is null then raise exception 'Service save could not be confirmed.'; end if;
  return to_jsonb(v_row);
end $$;

create or replace function public.delete_owner_service(p_parlour_id uuid,p_service_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_used boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to manage services.';
  end if;
  perform 1 from public.services where id=p_service_id and parlour_id=p_parlour_id for update;
  if not found then raise exception 'Service not found in this branch.'; end if;
  select exists(select 1 from public.appointment_services x where x.service_id=p_service_id) into v_used;
  if v_used then
    update public.services set is_active=false where id=p_service_id and parlour_id=p_parlour_id;
    return jsonb_build_object('deactivated',true,'deleted',false);
  end if;
  delete from public.services where id=p_service_id and parlour_id=p_parlour_id;
  return jsonb_build_object('deactivated',false,'deleted',true);
end $$;

create or replace function public.upsert_branch_customer(p_parlour_id uuid,p_name text,p_phone text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_phone text; v_row public.customers%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager','receptionist']::text[])) then
    raise exception 'You do not have permission to manage customers.';
  end if;
  v_phone:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>120 or v_phone !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid customer name and 10-digit Indian mobile number.';
  end if;
  insert into public.customers(parlour_id,name,phone) values(p_parlour_id,btrim(p_name),v_phone)
  on conflict(parlour_id,phone) do update set name=excluded.name
  returning * into v_row;
  return to_jsonb(v_row);
end $$;

create or replace function public.get_owner_publish_readiness(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_p public.parlours%rowtype; v_missing text[]:=array[]::text[];
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.* into v_p from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_p.organization_id is null then raise exception 'Parlour unavailable.'; end if;
  v_org:=v_p.organization_id;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an owner can check publishing readiness.';
  end if;
  if length(btrim(coalesce(v_p.name,'')))<2 then v_missing:=array_append(v_missing,'Add the parlour name (Settings).'); end if;
  if coalesce(v_p.phone,'') !~ '^[6-9][0-9]{9}$' then v_missing:=array_append(v_missing,'Add a valid 10-digit contact number (Settings).'); end if;
  if length(btrim(coalesce(v_p.address,'')))=0 then v_missing:=array_append(v_missing,'Add the parlour address (Settings).'); end if;
  if length(btrim(coalesce(v_p.city,'')))=0 then v_missing:=array_append(v_missing,'Add the city (Settings).'); end if;
  if not exists(select 1 from public.services s where s.parlour_id=p_parlour_id and s.is_active and length(btrim(s.name))>0) then
    v_missing:=array_append(v_missing,'Add at least one active service (Services tab).');
  end if;
  if not exists(select 1 from public.business_hours h where h.parlour_id=p_parlour_id and h.is_open
      and h.opening_time is not null and h.closing_time>h.opening_time) then
    v_missing:=array_append(v_missing,'Set business hours with at least one open day (Settings).');
  end if;
  if exists(select 1 from public.business_hours h where h.parlour_id=p_parlour_id and h.is_open
      and (h.opening_time is null or h.closing_time is null or h.closing_time<=h.opening_time
        or ((h.break_start is null)<>(h.break_end is null))
        or (h.break_start is not null and (h.break_end<=h.break_start or h.break_start<h.opening_time or h.break_end>h.closing_time)))) then
    v_missing:=array_append(v_missing,'Fix opening, closing or break times in Settings.');
  end if;
  return jsonb_build_object('status',v_p.status,'missing',to_jsonb(v_missing));
end $$;

create or replace function public.publish_owner_parlour(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_p public.parlours%rowtype; v_ready jsonb; v_missing jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select * into v_p from public.parlours where id=p_parlour_id for update;
  if not found or v_p.organization_id is null then raise exception 'Parlour unavailable.'; end if;
  v_org:=v_p.organization_id;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an owner can publish this parlour.';
  end if;
  if v_p.status='published' then return jsonb_build_object('ok',true,'status','published','missing','[]'::jsonb); end if;
  if v_p.status<>'draft' then raise exception 'Only a draft parlour can be published.'; end if;
  v_ready:=public.get_owner_publish_readiness(p_parlour_id);
  v_missing:=v_ready->'missing';
  if jsonb_array_length(v_missing)>0 then return jsonb_build_object('ok',false,'status',v_p.status,'missing',v_missing); end if;
  update public.parlours set status='published' where id=p_parlour_id and status='draft';
  return jsonb_build_object('ok',true,'status','published','missing','[]'::jsonb);
end $$;

-- Tight, explicit RPC ACLs. No table grants or RLS policy changes in this migration.
revoke all on function public.get_my_profile() from public,anon;
revoke all on function public.save_my_profile(text,text) from public,anon;
revoke all on function public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb) from public,anon;
revoke all on function public.get_owner_parlour_data(uuid) from public,anon;
revoke all on function public.save_owner_service(uuid,uuid,text,text,numeric,int,boolean) from public,anon;
revoke all on function public.delete_owner_service(uuid,uuid) from public,anon;
revoke all on function public.upsert_branch_customer(uuid,text,text) from public,anon;
revoke all on function public.get_owner_publish_readiness(uuid) from public,anon;
revoke all on function public.publish_owner_parlour(uuid) from public,anon;
grant execute on function public.get_my_profile() to authenticated;
grant execute on function public.save_my_profile(text,text) to authenticated;
grant execute on function public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb) to authenticated;
grant execute on function public.get_owner_parlour_data(uuid) to authenticated;
grant execute on function public.save_owner_service(uuid,uuid,text,text,numeric,int,boolean) to authenticated;
grant execute on function public.delete_owner_service(uuid,uuid) to authenticated;
grant execute on function public.upsert_branch_customer(uuid,text,text) to authenticated;
grant execute on function public.get_owner_publish_readiness(uuid) to authenticated;
grant execute on function public.publish_owner_parlour(uuid) to authenticated;

do $verify$
declare v_count int; v_bad int;
begin
  select count(*) into v_count from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname=any(array['get_my_profile','save_my_profile','save_owner_parlour_settings','get_owner_parlour_data','save_owner_service','delete_owner_service','upsert_branch_customer','get_owner_publish_readiness','publish_owner_parlour']);
  if v_count<>9 then raise exception 'Migration 06 verification failed: expected 9 functions, found %.',v_count; end if;
  select count(*) into v_bad from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname=any(array['get_my_profile','save_my_profile','save_owner_parlour_settings','get_owner_parlour_data','save_owner_service','delete_owner_service','upsert_branch_customer','get_owner_publish_readiness','publish_owner_parlour'])
    and (not p.prosecdef or not ('search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[])))
      or has_function_privilege('anon',p.oid,'EXECUTE')
      or exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
      or not has_function_privilege('authenticated',p.oid,'EXECUTE'));
  if v_bad<>0 then raise exception 'Migration 06 verification failed: % function ACL/security mismatches.',v_bad; end if;
end $verify$;

select jsonb_build_object(
 'migration','06_owner_operations_rpc',
 'database',current_database(),
 'functions',jsonb_build_array(
  'get_my_profile()','save_my_profile(text,text)','save_owner_parlour_settings(uuid,jsonb,text[],jsonb)',
  'get_owner_parlour_data(uuid)','save_owner_service(uuid,uuid,text,text,numeric,integer,boolean)',
  'delete_owner_service(uuid,uuid)','upsert_branch_customer(uuid,text,text)',
  'get_owner_publish_readiness(uuid)','publish_owner_parlour(uuid)'
 ),
 'security_definer',true,'fixed_search_path',true,'authenticated_execute',true,
 'anon_execute',false,'public_execute',false,
 'table_grants_changed',false,'table_policies_changed',false,'storage_changed',false,
 'existing_rows_changed',false
)::text as migration_06_verification;
commit;
