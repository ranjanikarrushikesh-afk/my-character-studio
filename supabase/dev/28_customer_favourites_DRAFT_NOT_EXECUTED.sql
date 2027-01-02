-- Migration 28 — Customer favourites
-- TARGET: Parlour-Saathi-Dev only.
-- STATUS: DRAFT — NOT EXECUTED.
-- Additive only: does not modify existing customer, parlour, booking, review or auth rows.

BEGIN;

CREATE TABLE IF NOT EXISTS public.customer_favourites (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  parlour_id uuid NOT NULL REFERENCES public.parlours(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT customer_favourites_pkey PRIMARY KEY (user_id, parlour_id)
);

CREATE INDEX IF NOT EXISTS customer_favourites_user_created_idx
  ON public.customer_favourites (user_id, created_at DESC);

ALTER TABLE public.customer_favourites ENABLE ROW LEVEL SECURITY;

-- All browser access is through the narrow authenticated RPCs below.
-- No direct anon/authenticated table access and no RLS policies.
REVOKE ALL ON TABLE public.customer_favourites FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.add_customer_favourite(p_parlour_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.customer_accounts ca WHERE ca.user_id = v_user_id
  ) THEN
    RAISE EXCEPTION 'Registered customer account required'
      USING ERRCODE = '42501';
  END IF;

  IF p_parlour_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.parlours p
    LEFT JOIN public.organizations o ON o.id = p.organization_id
    WHERE p.id = p_parlour_id
      AND p.status = 'published'
      AND (p.organization_id IS NULL OR o.status = 'active')
  ) THEN
    RAISE EXCEPTION 'Parlour is not publicly available'
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.customer_favourites (user_id, parlour_id)
  VALUES (v_user_id, p_parlour_id)
  ON CONFLICT (user_id, parlour_id) DO NOTHING;

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.remove_customer_favourite(p_parlour_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.customer_accounts ca WHERE ca.user_id = v_user_id
  ) THEN
    RAISE EXCEPTION 'Registered customer account required'
      USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.customer_favourites
  WHERE user_id = v_user_id
    AND parlour_id = p_parlour_id;

  RETURN FOUND;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_my_customer_favourites()
RETURNS TABLE (
  id uuid,
  name text,
  address text,
  area text,
  city text,
  state text,
  pincode text,
  latitude double precision,
  longitude double precision,
  saved_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.customer_accounts ca WHERE ca.user_id = v_user_id
  ) THEN
    RAISE EXCEPTION 'Registered customer account required'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    p.id, p.name, p.address, p.area, p.city, p.state, p.pincode,
    p.latitude, p.longitude, f.created_at
  FROM public.customer_favourites f
  JOIN public.parlours p ON p.id = f.parlour_id
  LEFT JOIN public.organizations o ON o.id = p.organization_id
  WHERE f.user_id = v_user_id
    AND p.status = 'published'
    AND (p.organization_id IS NULL OR o.status = 'active')
  ORDER BY f.created_at DESC, p.name, p.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.add_customer_favourite(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.remove_customer_favourite(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.list_my_customer_favourites() FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.add_customer_favourite(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remove_customer_favourite(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_my_customer_favourites() TO authenticated;

DO $verify$
DECLARE
  v_rls boolean;
  v_anon boolean;
  v_auth boolean;
BEGIN
  SELECT c.relrowsecurity INTO v_rls
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'customer_favourites';

  IF v_rls IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Migration 28 verification failed: RLS is not enabled';
  END IF;

  SELECT
    has_table_privilege('anon', 'public.customer_favourites', 'SELECT')
      OR has_table_privilege('anon', 'public.customer_favourites', 'INSERT')
      OR has_table_privilege('anon', 'public.customer_favourites', 'DELETE'),
    has_table_privilege('authenticated', 'public.customer_favourites', 'SELECT')
      OR has_table_privilege('authenticated', 'public.customer_favourites', 'INSERT')
      OR has_table_privilege('authenticated', 'public.customer_favourites', 'DELETE')
  INTO v_anon, v_auth;

  IF v_anon OR v_auth THEN
    RAISE EXCEPTION 'Migration 28 verification failed: browser/PUBLIC table grants remain';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.add_customer_favourite(uuid)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.remove_customer_favourite(uuid)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.list_my_customer_favourites()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.add_customer_favourite(uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.remove_customer_favourite(uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.list_my_customer_favourites()', 'EXECUTE')
 THEN
    RAISE EXCEPTION 'Migration 28 verification failed: RPC execute ACL mismatch';
  END IF;
END;
$verify$;

COMMIT;

-- Expected: table created with RLS; no direct browser table grants/policies;
-- authenticated-only RPC execution; no existing rows changed.
SELECT jsonb_pretty(jsonb_build_object(
  'database', current_database(),
  'table_exists', to_regclass('public.customer_favourites') IS NOT NULL,
  'rls_enabled', (
    SELECT c.relrowsecurity FROM pg_class c
    WHERE c.oid = to_regclass('public.customer_favourites')
  ),
  'table_rows', (SELECT count(*) FROM public.customer_favourites),
  'authenticated_can_select_table', has_table_privilege('authenticated', 'public.customer_favourites', 'SELECT'),
  'anon_can_select_table', has_table_privilege('anon', 'public.customer_favourites', 'SELECT'),
  'authenticated_add_rpc', has_function_privilege('authenticated', 'public.add_customer_favourite(uuid)', 'EXECUTE'),
  'authenticated_remove_rpc', has_function_privilege('authenticated', 'public.remove_customer_favourite(uuid)', 'EXECUTE'),
  'authenticated_list_rpc', has_function_privilege('authenticated', 'public.list_my_customer_favourites()', 'EXECUTE'),
  'anon_add_rpc', has_function_privilege('anon', 'public.add_customer_favourite(uuid)', 'EXECUTE'),
  'anon_remove_rpc', has_function_privilege('anon', 'public.remove_customer_favourite(uuid)', 'EXECUTE'),
  'anon_list_rpc', has_function_privilege('anon', 'public.list_my_customer_favourites()', 'EXECUTE')
)) AS migration_28_verification;
