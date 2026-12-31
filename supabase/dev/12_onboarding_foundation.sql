-- Parlour Saathi: recovered onboarding foundation
-- Source recovered read-only from Parlour-Saathi-Dev on 2026-12-31.
-- This file documents/reproduces the existing onboarding RPC and its parlour
-- creator trigger. It is NOT approved for execution against populated Dev or
-- Production. The base tables, constraints, and membership columns must exist.
-- Review the preflight and postconditions before any fresh-project execution.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.profiles') IS NULL
     OR to_regclass('public.organizations') IS NULL
     OR to_regclass('public.parlours') IS NULL
     OR to_regclass('public.parlour_members') IS NULL
     OR to_regclass('public.organization_members') IS NULL
     OR to_regclass('public.business_hours') IS NULL THEN
    RAISE EXCEPTION 'Onboarding foundation preflight failed: required public tables are missing.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon')
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    RAISE EXCEPTION 'Onboarding foundation preflight failed: Supabase API roles are missing.';
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.add_parlour_creator()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
  INSERT INTO public.parlour_members (parlour_id, user_id, role)
  VALUES (NEW.id, NEW.created_by, 'owner');
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.add_parlour_creator() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS after_parlour_created ON public.parlours;
CREATE TRIGGER after_parlour_created
AFTER INSERT ON public.parlours
FOR EACH ROW
EXECUTE FUNCTION public.add_parlour_creator();

CREATE OR REPLACE FUNCTION public.create_parlour_onboarding_v1(
  p_owner_name text,
  p_phone text,
  p_parlour_name text,
  p_address text,
  p_area text,
  p_city text,
  p_state text,
  p_pincode text,
  p_latitude double precision,
  p_longitude double precision,
  p_weekly_hours jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'auth', 'pg_temp'
AS $function$
DECLARE
  v_user_id uuid;
  v_org_id uuid;
  v_parlour_id uuid;
  v_org_slug text;
  v_parlour_slug text;
  v_base_slug text;
  v_existing_count integer;
  v_existing_parlour_id uuid;
  v_existing_org_id uuid;
  v_hours_count integer;
  v_hours_unique integer;
BEGIN
  -- 1. Require authenticated user
  v_user_id := auth.uid();

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.'
      USING ERRCODE = '42501';
  END IF;

  -- 2. Prevent concurrent duplicate onboarding
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_user_id::text, 0)
  );

  -- 3. Validate essential input
  IF nullif(btrim(p_owner_name), '') IS NULL
     OR nullif(btrim(p_parlour_name), '') IS NULL
     OR nullif(btrim(p_address), '') IS NULL
     OR nullif(btrim(p_city), '') IS NULL THEN
    RAISE EXCEPTION 'Owner name, parlour name, address and city are required.';
  END IF;

  IF p_phone IS NULL OR btrim(p_phone) !~ '^[6-9][0-9]{9}$' THEN
    RAISE EXCEPTION 'A valid 10-digit Indian mobile number is required.';
  END IF;

  IF p_latitude IS NOT NULL
     AND (p_latitude < -90 OR p_latitude > 90) THEN
    RAISE EXCEPTION 'Invalid latitude.';
  END IF;

  IF p_longitude IS NOT NULL
     AND (p_longitude < -180 OR p_longitude > 180) THEN
    RAISE EXCEPTION 'Invalid longitude.';
  END IF;

  -- 4. Validate all seven business-hour entries
  IF p_weekly_hours IS NULL
     OR jsonb_typeof(p_weekly_hours) <> 'array' THEN
    RAISE EXCEPTION 'Weekly hours must be a JSON array.';
  END IF;

  SELECT count(*), count(DISTINCT x.day_of_week)
    INTO v_hours_count, v_hours_unique
  FROM jsonb_to_recordset(p_weekly_hours) AS x(
    day_of_week integer,
    is_open boolean,
    opening_time time,
    closing_time time,
    break_start time,
    break_end time
  );

  IF v_hours_count <> 7 OR v_hours_unique <> 7 THEN
    RAISE EXCEPTION 'Exactly seven unique weekly-hour entries are required.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_to_recordset(p_weekly_hours) AS x(
      day_of_week integer,
      is_open boolean,
      opening_time time,
      closing_time time,
      break_start time,
      break_end time
    )
    WHERE x.day_of_week NOT BETWEEN 0 AND 6
       OR x.is_open IS NULL
       OR (
         x.is_open = true
         AND (
           x.opening_time IS NULL
           OR x.closing_time IS NULL
           OR x.closing_time <= x.opening_time
         )
       )
       OR ((x.break_start IS NULL) <> (x.break_end IS NULL))
       OR (
         x.break_start IS NOT NULL
         AND (
           x.break_start >= x.break_end
           OR x.opening_time IS NULL
           OR x.closing_time IS NULL
           OR x.break_start < x.opening_time
           OR x.break_end > x.closing_time
         )
       )
  ) THEN
    RAISE EXCEPTION 'One or more business-hour entries are invalid.';
  END IF;

  -- 5. Safe retry: verify the existing onboarding matches exactly
  SELECT count(*)
    INTO v_existing_count
  FROM public.parlour_members pm
  WHERE pm.user_id = v_user_id
    AND pm.role = 'owner'
    AND pm.is_active = true;

  IF v_existing_count > 1 THEN
    RAISE EXCEPTION 'Multiple active branch-owner memberships exist. Manual review required.';
  END IF;

  IF v_existing_count = 1 THEN
    SELECT p.id, p.organization_id
      INTO v_existing_parlour_id, v_existing_org_id
    FROM public.parlour_members pm
    JOIN public.parlours p ON p.id = pm.parlour_id
    WHERE pm.user_id = v_user_id
      AND pm.role = 'owner'
      AND pm.is_active = true
    LIMIT 1;

    IF v_existing_org_id IS NULL OR NOT EXISTS (
      SELECT 1
      FROM public.organization_members om
      WHERE om.organization_id = v_existing_org_id
        AND om.user_id = v_user_id
        AND om.role = 'org_owner'
        AND om.is_active = true
    ) THEN
      RAISE EXCEPTION 'Existing branch requires organization recovery before onboarding retry.';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.profiles pr
      WHERE pr.id = v_user_id
        AND pr.full_name IS NOT DISTINCT FROM btrim(p_owner_name)
        AND pr.phone IS NOT DISTINCT FROM p_phone
    ) THEN
      RAISE EXCEPTION 'Existing owner profile differs from retry data. No changes applied.';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.parlours p
      JOIN public.organizations o ON o.id = p.organization_id
      WHERE p.id = v_existing_parlour_id
        AND p.organization_id = v_existing_org_id
        AND p.name IS NOT DISTINCT FROM btrim(p_parlour_name)
        AND p.phone IS NOT DISTINCT FROM p_phone
        AND p.address IS NOT DISTINCT FROM btrim(p_address)
        AND p.area IS NOT DISTINCT FROM nullif(btrim(p_area), '')
        AND p.city IS NOT DISTINCT FROM btrim(p_city)
        AND p.state IS NOT DISTINCT FROM coalesce(nullif(btrim(p_state), ''), 'Maharashtra')
        AND p.pincode IS NOT DISTINCT FROM nullif(btrim(p_pincode), '')
        AND p.latitude IS NOT DISTINCT FROM p_latitude
        AND p.longitude IS NOT DISTINCT FROM p_longitude
        AND o.name IS NOT DISTINCT FROM btrim(p_parlour_name)
    ) THEN
      RAISE EXCEPTION 'Existing parlour details differ from retry data. No changes applied.';
    END IF;

    IF (
      SELECT count(*)
      FROM public.business_hours
      WHERE parlour_id = v_existing_parlour_id
    ) <> 7 OR EXISTS (
      SELECT 1
      FROM jsonb_to_recordset(p_weekly_hours) AS x(
        day_of_week integer,
        is_open boolean,
        opening_time time,
        closing_time time,
        break_start time,
        break_end time
      )
      LEFT JOIN public.business_hours bh
        ON bh.parlour_id = v_existing_parlour_id
       AND bh.day_of_week = x.day_of_week
      WHERE bh.parlour_id IS NULL
         OR bh.is_open IS DISTINCT FROM x.is_open
         OR bh.opening_time IS DISTINCT FROM x.opening_time
         OR bh.closing_time IS DISTINCT FROM x.closing_time
         OR bh.break_start IS DISTINCT FROM x.break_start
         OR bh.break_end IS DISTINCT FROM x.break_end
    ) THEN
      RAISE EXCEPTION 'Existing business hours differ from retry data. No changes applied.';
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'reused', true,
      'organization_id', v_existing_org_id,
      'parlour_id', v_existing_parlour_id
    );
  END IF;

  -- 6. Save authenticated owner's profile
  INSERT INTO public.profiles (id, full_name, phone)
  VALUES (v_user_id, btrim(p_owner_name), p_phone)
  ON CONFLICT (id) DO UPDATE
    SET full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone;

  -- 7. Generate unique organization and branch IDs/slugs
  v_org_id := gen_random_uuid();
  v_parlour_id := gen_random_uuid();
  v_base_slug := trim(
    BOTH '-' FROM regexp_replace(
      lower(btrim(p_parlour_name)),
      '[^a-z0-9]+',
      '-',
      'g'
    )
  );

  IF v_base_slug = '' THEN
    v_base_slug := 'parlour';
  END IF;

  v_org_slug := left(v_base_slug, 45) || '-org-' || left(v_org_id::text, 8);
  v_parlour_slug := left(v_base_slug, 45) || '-' || left(v_parlour_id::text, 8);

  -- 8. Create organization
  INSERT INTO public.organizations (
    id, name, slug, status, created_by
  )
  VALUES (
    v_org_id, btrim(p_parlour_name), v_org_slug, 'active', v_user_id
  );

  -- 9. Create first branch; AFTER INSERT trigger creates branch-owner membership
  INSERT INTO public.parlours (
    id, organization_id, name, slug, phone, address, area, city, state,
    pincode, latitude, longitude, status, created_by
  )
  VALUES (
    v_parlour_id, v_org_id, btrim(p_parlour_name), v_parlour_slug, p_phone,
    btrim(p_address), nullif(btrim(p_area), ''), btrim(p_city),
    coalesce(nullif(btrim(p_state), ''), 'Maharashtra'),
    nullif(btrim(p_pincode), ''), p_latitude, p_longitude, 'draft', v_user_id
  );

  -- 10. Create organization-owner membership
  INSERT INTO public.organization_members (
    organization_id, user_id, role
  )
  VALUES (v_org_id, v_user_id, 'org_owner');

  -- 11. Save all seven business-hour entries
  INSERT INTO public.business_hours (
    parlour_id, day_of_week, is_open, opening_time, closing_time,
    break_start, break_end
  )
  SELECT
    v_parlour_id, x.day_of_week, x.is_open, x.opening_time,
    x.closing_time, x.break_start, x.break_end
  FROM jsonb_to_recordset(p_weekly_hours) AS x(
    day_of_week integer,
    is_open boolean,
    opening_time time,
    closing_time time,
    break_start time,
    break_end time
  );

  -- 12. Return created IDs
  RETURN jsonb_build_object(
    'success', true,
    'reused', false,
    'organization_id', v_org_id,
    'parlour_id', v_parlour_id
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.create_parlour_onboarding_v1(
  text, text, text, text, text, text, text, text,
  double precision, double precision, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_parlour_onboarding_v1(
  text, text, text, text, text, text, text, text,
  double precision, double precision, jsonb
) TO authenticated;

DO $verify$
DECLARE
  v_onboarding oid;
  v_trigger_fn oid;
BEGIN
  SELECT p.oid INTO v_onboarding
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'create_parlour_onboarding_v1'
    AND pg_get_function_identity_arguments(p.oid) =
      'p_owner_name text, p_phone text, p_parlour_name text, p_address text, p_area text, p_city text, p_state text, p_pincode text, p_latitude double precision, p_longitude double precision, p_weekly_hours jsonb';

  SELECT p.oid INTO v_trigger_fn
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'add_parlour_creator'
    AND p.pronargs = 0;

  IF v_onboarding IS NULL OR v_trigger_fn IS NULL THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: expected functions are missing.';
  END IF;

  IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_onboarding)
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid = v_trigger_fn) THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: SECURITY DEFINER is required.';
  END IF;

  IF (SELECT proconfig FROM pg_proc WHERE oid = v_onboarding)
       IS DISTINCT FROM ARRAY['search_path=pg_catalog, public, auth, pg_temp']::text[]
     OR (SELECT proconfig FROM pg_proc WHERE oid = v_trigger_fn)
       IS DISTINCT FROM ARRAY['search_path=pg_catalog, public, pg_temp']::text[] THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: fixed search_path does not match the recovered definitions.';
  END IF;

  IF (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid = v_onboarding) <> 'postgres'
     OR (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid = v_trigger_fn) <> 'postgres' THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: both SECURITY DEFINER functions must be owned by postgres.';
  END IF;

  IF NOT has_function_privilege('authenticated', v_onboarding, 'EXECUTE')
     OR has_function_privilege('anon', v_onboarding, 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM aclexplode(coalesce(
         (SELECT proacl FROM pg_proc WHERE oid = v_onboarding),
         acldefault('f', (SELECT proowner FROM pg_proc WHERE oid = v_onboarding))
       )) a
       WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: onboarding RPC ACL is not authenticated-only.';
  END IF;

  IF has_function_privilege('anon', v_trigger_fn, 'EXECUTE')
     OR has_function_privilege('authenticated', v_trigger_fn, 'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM aclexplode(coalesce(
         (SELECT proacl FROM pg_proc WHERE oid = v_trigger_fn),
         acldefault('f', (SELECT proowner FROM pg_proc WHERE oid = v_trigger_fn))
       )) a
       WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: trigger function must not be browser/PUBLIC executable.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'parlours'
      AND t.tgname = 'after_parlour_created'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
      AND t.tgfoid = v_trigger_fn
  ) THEN
    RAISE EXCEPTION 'Onboarding foundation verification failed: active parlour creator trigger is missing.';
  END IF;
END
$verify$;

COMMIT;
