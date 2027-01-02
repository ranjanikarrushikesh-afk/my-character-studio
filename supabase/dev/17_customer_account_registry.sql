-- Parlour Saathi / Dev only
-- Migration 17: authoritative platform-wide customer account registration.
-- Customer identity is separate from a personal profile and from parlour guest records.
-- Existing authenticated customer links are backfilled; unlinked guest rows are untouched.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

create table if not exists public.customer_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  phone text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint customer_accounts_full_name_check check (length(btrim(full_name)) between 2 and 120),
  constraint customer_accounts_phone_check check (phone ~ '^[6-9][0-9]{9}$')
);

alter table public.customer_accounts enable row level security;
revoke all on table public.customer_accounts from public, anon, authenticated;

-- Preserve existing linked customer accounts only. Guest records with user_id NULL
-- do not create platform accounts. Profiles are preferred for canonical details.
insert into public.customer_accounts(user_id, full_name, phone)
select
  c.user_id,
  coalesce(nullif(btrim(p.full_name), ''), min(nullif(btrim(c.name), ''))),
  coalesce(nullif(regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g'), ''), min(c.phone))
from public.customers c
join auth.users u on u.id = c.user_id and u.email_confirmed_at is not null
left join public.profiles p on p.id = c.user_id
where c.user_id is not null
group by c.user_id, p.full_name, p.phone
having coalesce(nullif(btrim(p.full_name), ''), min(nullif(btrim(c.name), ''))) is not null
   and coalesce(nullif(regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g'), ''), min(c.phone)) ~ '^[6-9][0-9]{9}$'
on conflict (user_id) do nothing;

create or replace function public.get_my_customer_account()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_account jsonb;
begin
  if v_uid is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;
  select jsonb_build_object(
    'user_id', ca.user_id,
    'full_name', ca.full_name,
    'phone', ca.phone,
    'created_at', ca.created_at,
    'updated_at', ca.updated_at
  ) into v_account
  from public.customer_accounts ca
  where ca.user_id = v_uid;
  return coalesce(v_account, 'null'::jsonb);
end;
$function$;

create or replace function public.register_my_customer_account(
  p_full_name text,
  p_phone text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_email_confirmed_at timestamptz;
  v_name text := btrim(coalesce(p_full_name, ''));
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_account public.customer_accounts%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;

  select u.email_confirmed_at into v_email_confirmed_at
  from auth.users u where u.id = v_uid;

  if v_email_confirmed_at is null then
    raise exception 'Please confirm your email before creating a Customer account.' using errcode = '42501';
  end if;
  if length(v_name) < 2 or length(v_name) > 120 then
    raise exception 'Enter a valid name (2–120 characters).' using errcode = '22023';
  end if;
  if v_phone !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid 10-digit Indian mobile number.' using errcode = '22023';
  end if;

  -- Keep the general personal profile and platform customer account in sync,
  -- but grant Customer capability only through this explicit registration RPC.
  insert into public.profiles(id, full_name, phone)
  values (v_uid, v_name, v_phone)
  on conflict (id) do update
    set full_name = excluded.full_name,
        phone = excluded.phone;

  insert into public.customer_accounts(user_id, full_name, phone)
  values (v_uid, v_name, v_phone)
  on conflict (user_id) do update
    set full_name = excluded.full_name,
        phone = excluded.phone,
        updated_at = now()
  returning * into v_account;

  return jsonb_build_object(
    'user_id', v_account.user_id,
    'full_name', v_account.full_name,
    'phone', v_account.phone,
    'created_at', v_account.created_at,
    'updated_at', v_account.updated_at
  );
end;
$function$;

revoke all on function public.get_my_customer_account() from public, anon, authenticated;
revoke all on function public.register_my_customer_account(text, text) from public, anon, authenticated;
grant execute on function public.get_my_customer_account() to authenticated;
grant execute on function public.register_my_customer_account(text, text) to authenticated;

do $verify$
declare
  v_get oid := to_regprocedure('public.get_my_customer_account()');
  v_register oid := to_regprocedure('public.register_my_customer_account(text,text)');
begin
  if to_regclass('public.customer_accounts') is null
     or v_get is null or v_register is null then
    raise exception 'Migration 17 verification failed: customer account table or RPC missing.';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.customer_accounts'::regclass) then
    raise exception 'Migration 17 verification failed: RLS must be enabled.';
  end if;
  if has_table_privilege('anon','public.customer_accounts','SELECT')
     or has_table_privilege('authenticated','public.customer_accounts','SELECT')
     or has_table_privilege('anon','public.customer_accounts','INSERT')
     or has_table_privilege('authenticated','public.customer_accounts','INSERT') then
    raise exception 'Migration 17 verification failed: browser roles retain direct table access.';
  end if;
  if not (select prosecdef from pg_proc where oid=v_get)
     or not (select prosecdef from pg_proc where oid=v_register) then
    raise exception 'Migration 17 verification failed: RPCs must be SECURITY DEFINER.';
  end if;
  if has_function_privilege('anon',v_get,'EXECUTE')
     or has_function_privilege('anon',v_register,'EXECUTE')
     or not has_function_privilege('authenticated',v_get,'EXECUTE')
     or not has_function_privilege('authenticated',v_register,'EXECUTE') then
    raise exception 'Migration 17 verification failed: RPC EXECUTE grants are incorrect.';
  end if;
end;
$verify$;

commit;
