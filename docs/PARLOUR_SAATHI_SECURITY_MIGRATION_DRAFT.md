# Parlour Saathi — Dev Security Migration Draft

Status: DESIGN DRAFT ONLY — NOT EXECUTABLE SQL  
Target: Supabase project `Parlour-Saathi-Dev` (`vubhtxgtyaercnjvaopx`)  
Production project is explicitly out of scope.  
Prepared: 2026-12-31

## 1. Non-negotiable rollout rules

- Do not apply this document to Production.
- Do not run a blanket `REVOKE` or create policies until the full policy/RPC dependency matrix is reviewed.
- Preserve existing Dev data, onboarding records, helper functions, triggers, and the tested idempotent behavior of `create_parlour_onboarding_v1`.
- Keep all work on `parlour-saathi-dev-rpc-integration`; do not merge PR #1.
- Every migration must be transactional where PostgreSQL permits, repeat-safe, and followed by a single-cell verification query.
- Never expose service-role keys or WhatsApp access tokens to the browser.

## 2. Current verified baseline

- 12 public tables: `appointment_services`, `appointments`, `business_hours`, `customers`, `organization_members`, `organizations`, `parlour_members`, `parlours`, `profiles`, `reviews`, `services`, `whatsapp_connections`.
- RLS is enabled on all 12 tables; no table policies currently exist.
- No Storage buckets or Storage object policies currently exist in Dev.
- Existing helper functions: `is_organization_member(uuid)`, `has_organization_role(uuid,text[])`, `is_parlour_member(uuid)`, `has_parlour_role(uuid,text[])`, `has_parlour_access(uuid)`.
- Existing atomic onboarding RPC: `create_parlour_onboarding_v1(...)`; retry equality checks and no-overwrite behavior have been tested.
- Seven frontend booking/marketplace RPCs are expected but absent: `save_owner_booking`, `create_customer_booking`, `list_public_parlours_v2`, `get_public_parlour_catalog`, `get_public_busy_slots`, `get_my_customer_appointments`, `cancel_customer_booking`.
- Additional write RPCs are required for profile, parlour settings, business hours, services, branch customers, publish action, and customer reviews.
- Dev currently has no Storage bucket; frontend expects `parlour-logos`.
- Integrity preflight previously returned zero for the nine checked mismatch counters. This is a point-in-time result, not a future-write guarantee.

## 3. Security design

### Identity and roles

- Platform Admin: separate platform-level authorization; never inferred from a parlour membership.
- Organization roles: `org_owner`, `org_admin`; active organization membership required.
- Branch roles: `owner`, `manager`, `receptionist`, `staff`; active branch membership required.
- Customer: authenticated identity; can access only their own customer-linked records and eligible bookings.
- Inactive memberships grant no access. Membership history remains auditable.

### Table access strategy

| Table | Intended access | Write path |
|---|---|---|
| profiles | Own profile only | `save_my_profile` RPC (or narrowly scoped own-row policy after column review) |
| organizations | Active org members, own org only | Dedicated organization RPCs |
| organization_members | Own membership visibility; org owner/admin management through RPC | Dedicated membership RPCs |
| parlours | Branch team only; public fields never exposed through unrestricted table SELECT | Owner/settings/publish RPCs; public listing RPC |
| parlour_members | Own membership; authorized org/branch administration | Dedicated membership RPCs |
| services | Authorized branch team; public active services through catalogue RPC | `save_service`, `delete_service` |
| business_hours | Authorized branch team; public hours through catalogue RPC | `save_business_hours` |
| customers | Strict branch-scoped access; phone visibility limited by role | `upsert_branch_customer` and narrowly scoped read RPCs |
| appointments | Branch-role-limited operational access; customer sees own bookings only | `save_owner_booking`, `create_customer_booking`, customer history/cancel RPCs |
| appointment_services | Only through authorized appointment operations; enforce service belongs to same branch | Booking RPCs |
| reviews | Public approved reviews only; customer sees/submits own review | `submit_customer_review`, moderation RPC |
| whatsapp_connections | Authorized org/branch owner roles only; metadata only | Server-side connection RPC/Edge Function |

Important: RLS is row-level, not column-level. Do not grant public SELECT on `parlours`, `customers`, `appointments`, or `reviews` merely because a row policy exists. Public marketplace data must come from explicit field-limited RPCs or safe views. Never return customer phone numbers, internal notes, auth IDs, WhatsApp identifiers, or owner-only settings in public payloads.

### RPC requirements

All SECURITY DEFINER RPCs must:
- Set a fixed safe `search_path` (e.g. `pg_catalog, public, auth, pg_temp`, only where required).
- Derive the actor from `auth.uid()`; never trust a caller-supplied user ID for identity.
- Validate active membership and exact role on every write.
- Validate that appointment, customer, service, and parlour all belong to the same branch.
- Enforce slot overlap and booking state transitions transactionally.
- Return only the minimum fields required by the caller.
- Revoke execute from PUBLIC/anon by default; grant authenticated or service_role only where required.
- Avoid returning private customer details in public availability responses.

Required RPC groups:
1. Booking: `save_owner_booking`, `create_customer_booking`, `get_my_customer_appointments`, `cancel_customer_booking`.
2. Marketplace: `list_public_parlours_v2`, `get_public_parlour_catalog`, `get_public_busy_slots`.
3. Profile: `save_my_profile`.
4. Branch operations: `save_parlour_settings`, `save_business_hours`, `save_service`, `delete_service`, `upsert_branch_customer`, `publish_parlour`.
5. Reviews: `submit_customer_review` (must insert `is_approved=false`), plus a separately authorized moderation path.
6. Organization and branch membership administration: dedicated invite/accept/role-change/deactivate/ownership-transfer RPCs before those UI features are enabled.

## 4. Data integrity work before policy rollout

Preflight exact column names and current data before adding constraints. Do not assume nullable `parlours.organization_id` can be made NOT NULL.

Required integrity guarantees:
- Appointment-service links must reference a service belonging to the appointment's parlour.
- Review appointment, when present, must belong to the same parlour as the review.
- Customer and appointment branch IDs must match.
- A customer booking must link to the authenticated customer identity.
- An organization must retain at least one active `org_owner`; block deactivation/removal of the last owner.
- A suspended organization or branch cannot accept new bookings or be newly published.
- Service deactivation/deletion must not corrupt historical appointment snapshots.
- Preserve existing unique indexes and tested onboarding retry semantics.

## 5. Storage design

- Create `parlour-logos` only after deciding the intended public delivery model.
- Store objects under a branch-scoped path such as `<parlour_uuid>/<random_object_name>`.
- Upload/delete authorization must verify active owner/admin authority for that exact branch.
- Public logo delivery may be public only if logos are intentionally public business assets; otherwise use signed URLs.
- Do not allow a caller to supply an arbitrary Storage path or delete another branch's object.
- Keep WhatsApp secrets in server-side secrets/Vault, never in the browser or public table.

## 6. Frontend migration dependencies

Before enabling restrictive grants/policies, move or confirm these direct operations:
- Profile upsert -> `save_my_profile` (or a strictly own-row policy).
- Onboarding extras currently update `parlours` directly -> branch settings RPC; preserve explicit partial-save retry behavior.
- Logo URL update currently writes `parlours` directly -> settings/logo RPC plus Storage authorization.
- Publish currently performs a direct `parlours` update -> `publish_parlour`.
- Business hours direct upsert -> `save_business_hours`.
- Service direct upsert/deactivate/delete -> service RPCs.
- Customer direct lookup/insert/update -> branch customer RPCs.
- Dashboard direct reads -> role-specific read RPCs or safe scoped views; do not expose phone/notes to all branch roles.
- Public marketplace/reviews/customer booking flows -> the seven missing RPCs and review RPC.

Multi-branch status (source reviewed 2026-12-31): the current Dev frontend no longer assumes a single branch. `get_my_owner_context()` returns active organization memberships and direct active branch memberships; the client filters suspended organizations/branches, derives the authorized branch list, restores the saved branch selection, and exposes a header branch switcher when more than one authorized branch exists. The legacy `resolveOwnerParlour()` wrapper currently selects the saved active branch or first authorized branch for initial entry; this is not the same as a create-branch workflow. No owner-facing add/create-branch workflow or dedicated branch-creation RPC was found in the current frontend/migration set. Before production, complete and test branch creation, org/branch administration, explicit first-time selection when multiple branches exist, and negative cross-organization/branch authorization. Do not silently treat branch switching as branch creation.

## 7. Implementation sequence

1. Schema and data preflight (read-only).
2. Add/verify integrity constraints and indexes only after data checks.
3. Add any missing helper functions; preserve existing helpers.
4. Implement RPCs in dependency groups and test them individually.
5. Update frontend calls so no required workflow depends on unsafe direct writes.
6. Apply least-privilege table grants and RLS policies.
7. Create Storage bucket and object policies.
8. Run negative authorization tests and two-device end-to-end tests.
9. Review migration diff and Dev results; only then consider a separate Production release plan.

## 8. Acceptance tests

- Anonymous user cannot read private table columns or unpublished branches.
- Customer A cannot read Customer B's profile, phone, appointments, or reviews.
- Branch A cannot read or mutate Branch B's operational data.
- Organization owner can administer only branches in their organization.
- Branch manager/receptionist/staff permissions differ as specified; staff cannot read unnecessary phone numbers or private notes.
- Customer can cancel only their own eligible future booking.
- Public busy-slot response contains intervals only, never customer identity or notes.
- A service from another branch cannot be attached to an appointment.
- Review submission is always unapproved until authorized moderation.
- Suspended entities cannot receive bookings or be published.
- Last active organization owner cannot be removed.
- Logo upload/delete is restricted to the authorized branch path.
- Existing onboarding same-payload retry returns the same IDs; changed payload is rejected without overwriting data.

## 9. Explicitly unresolved — do not guess in SQL

- Exact full column definitions for every table, especially `services` and optional parlour columns.
- Whether public logos should use public bucket delivery or signed URLs.
- Final staff phone/notes visibility and whether staff assignment is required before staff access is enabled.
- Exact organization invitation and branch membership UI flows.
- Final RPC signatures and response JSON contracts matched to the current frontend.
- Platform Admin identity and authorization source.

This document is a design/implementation draft, not a migration to paste into Supabase. The next executable SQL file must be generated only after the unresolved schema and RPC contract items are reconciled with the live Dev schema and current frontend.


## 10. Follow-up preflight — confirmed frontend contracts (2026-12-31)

The focused read-only Dev preflight confirms:
- `services` columns: `id uuid PK`, `parlour_id uuid NOT NULL`, `name text NOT NULL`, `description text NULL`, `price numeric NOT NULL DEFAULT 0`, `duration_minutes int NOT NULL DEFAULT 30`, `is_active boolean DEFAULT true`, `created_at timestamptz DEFAULT now()`.
- `parlours.organization_id` is nullable. Do not make it NOT NULL until a complete backfill and ownership mapping is separately verified.
- Dev Storage has no buckets and no object policies. The current frontend expects `parlour-logos`; this must be created only with the agreed public-asset delivery model and matching branch-scoped policies.
- Existing public function inventory is unchanged: onboarding RPC, five membership/access helpers, trigger functions, and the RLS auto-enable event trigger. The seven marketplace/booking RPCs below are not present yet.

### Exact RPC contracts already hard-coded in the current frontend

These signatures and JSON/row shapes are frontend compatibility requirements, not optional suggestions:

| RPC | Frontend arguments | Expected result |
|---|---|---|
| `save_owner_booking` | `p_parlour_id uuid, p_appointment_id uuid|null, p_customer_name text, p_customer_phone text, p_appointment_date date, p_start_time time, p_end_time time, p_total_amount numeric, p_status text, p_notes text, p_services jsonb` | JSON/result used to persist appointment and service snapshots; must support create and update idempotently |
| `create_customer_booking` | `p_parlour_id uuid, p_service_ids uuid[], p_booking_date date, p_start_time time, p_customer_name text, p_customer_phone text|null, p_notes text|null` | UUID appointment ID |
| `list_public_parlours_v2` | `p_search text|null, p_limit int, p_offset int` | Rows with `id,name,address,area,city,state,pincode,latitude,longitude` only |
| `get_public_parlour_catalog` | `p_parlour_id uuid` | JSON object `{parlour, services, business_hours}`; only published/public fields and active services |
| `get_public_busy_slots` | `p_parlour_id uuid, p_booking_date date` | Intervals only; never customer identity, phone, notes, or appointment IDs |
| `get_my_customer_appointments` | `p_limit int, p_offset int` | Authenticated customer's own booking rows only |
| `cancel_customer_booking` | `p_appointment_id uuid` | Cancellation result for own eligible future pending/confirmed booking only |

Additional direct frontend operations that must be moved behind secure contracts or deliberately narrowed:
- `get_my_profile`: own profile fields `id,full_name,phone,created_at`; existing read is self-filtered.
- `save_my_profile`: upsert own profile; never accept a different profile ID from the caller.
- `resolve_owner_context`: replace one-branch-only `parlour_members` lookup with active organization membership + active branch memberships and an explicit branch selection. Never infer owner from local storage.
- `get_owner_dashboard`: role-aware, branch-scoped data. Customer phone and private appointment notes must be excluded for roles that do not need them.
- `get_publish_readiness` / `publish_parlour`: readiness must be revalidated server-side in the publish transaction; only an authorized owner/org owner can publish a draft branch.
- `save_parlour_settings`: allowlist only real schema columns. Current frontend contains legacy optional keys such as `owner_name`, `contact_number`, and `parlour_name` that are not columns in the verified Dev schema; do not create them implicitly or write them.
- `save_business_hours`: accept exactly seven unique weekdays (0–6), validate times/breaks, upsert by existing unique key `(parlour_id,day_of_week)`.
- `save_service` / `delete_service`: branch-scope every service; retain historical `appointment_services` snapshots; deactivate rather than delete if referenced.
- `upsert_branch_customer`: normalize and validate phone, unique per branch, do not allow caller to link another user's auth identity.
- `submit_customer_review`: derive customer identity from `auth.uid()`, validate a completed appointment belonging to that customer and same branch, enforce one review per appointment, always insert `is_approved=false`.
- Review reads: own-review and approved-public-review reads must be separated so public consumers never see unapproved content or internal customer identifiers.

### Frontend security blockers confirmed

1. Current frontend still directly reads/writes several RLS-protected tables. Applying restrictive table grants before replacing these calls will break onboarding extras, profile, owner dashboard, settings, services, customers, reviews, and logo workflows.
2. Current review submission explicitly sends `is_approved=true`. This is not an authorization control; the client must be changed to call `submit_customer_review` and the database must force moderation state false.
3. Current `resolveOwnerParlour()` does not filter `is_active=true` and throws when it finds multiple branch memberships. It must be replaced with organization-aware branch selection before multi-branch accounts are enabled.
4. Current logo uploader expects a public URL and uses direct Storage upload/remove. Bucket creation, public delivery, object path validation, and Storage policies must be implemented together; do not create an empty public bucket as a placeholder.
5. Current frontend includes legacy schema fallbacks for parlour settings. The server contract must use the verified real columns and preserve partial-save/retry behavior without silently dropping data or creating columns.

### Migration staging decision

Do not yet apply blanket table grants, table policies, or Storage policies. Implement and test in this order:
A. Safe read RPCs and role-aware owner context.
B. Owner writes (profile, branch settings, hours, services, customer upsert, publish).
C. Customer booking, owner booking, busy slots, customer history/cancel.
D. Review submission/read/moderation.
E. Frontend migration away from direct table operations.
F. Only after all paths are migrated: least-privilege grants, RLS policies, and Storage bucket/policies.
G. Negative authorization tests and two-device tests.

The focused preflight was read-only. No Supabase database or Storage changes were made by this follow-up.


## 11. Executable migration 01 prepared (2026-12-31)

File: `supabase/dev/01_safe_read_rpc_foundation.sql`.

Status: committed to the Dev integration branch and **successfully executed in Supabase Dev on 2026-12-31**. The one-cell verification confirmed all four functions, fixed search paths, SECURITY DEFINER, anon/authenticated ACLs, and no changes to table grants, policies, or Storage.

It creates four SECURITY DEFINER functions with fixed search paths and explicit execute ACLs:
- `list_public_parlours_v2(text,integer,integer)`: published branch directory, limited public fields, bounded pagination.
- `get_public_parlour_catalog(uuid)`: published branch public profile, active services, and business hours only.
- `get_public_busy_slots(uuid,date)`: pending/confirmed time intervals only; no appointment/customer identifiers or notes.
- `get_my_owner_context()`: authenticated user's active organization memberships and branch memberships for explicit branch selection; informational only, never a substitute for authorization checks in write RPCs.

The migration has a schema preflight, transaction, explicit function ACLs, and one-cell JSON verification query. It deliberately does not change table grants, RLS policies, existing data, triggers, or Storage. Static file review confirmed those boundaries. Apply only to the isolated Dev project; inspect the single-cell verification result before any frontend integration.


## 12. Executable migration 02 and review frontend integration (2026-12-31)

File: `supabase/dev/02_review_security_rpc.sql`.

Status: committed to the Dev integration branch and **successfully executed in Supabase Dev**. The one-cell verification confirmed:
- `get_my_submitted_reviews()`: authenticated only; no anon or PUBLIC execute.
- `get_public_parlour_reviews(uuid)`: anon/authenticated execute; no PUBLIC execute; returns approved reviews only and omits customer and appointment identifiers.
- `submit_customer_review(uuid,uuid,integer,text)`: authenticated only; no anon or PUBLIC execute; derives customer identity from `auth.uid()`, requires the caller to own a completed appointment at the specified branch, and inserts with `is_approved=false`.
- All three functions are SECURITY DEFINER with fixed `search_path=pg_catalog, public, auth, pg_temp`.
- No existing review rows, table grants, RLS policies, or Storage objects were changed.

Frontend file `parlour_saathi_dev.html` was updated on this branch to route all three review operations through these RPCs. Direct `reviews` table reads/inserts were removed from the reviewed service block; client-supplied `is_approved=true` was removed. The submit handler unwraps the table-returning RPC's first row and preserves duplicate-review error handling. Public review rendering only uses rating/comment/date fields and does not require the omitted identifiers.

Important: this is a code/static integration checkpoint, not an end-to-end runtime test. The Dev frontend has not yet been tested on both devices against these RPCs. Do not tighten table grants or RLS until remaining direct operations are migrated and tested.


## 13. Executable migration 03 prepared — customer history and cancellation (2026-12-31)

File: `supabase/dev/03_customer_history_cancel_rpc.sql`.

Status: committed to the Dev integration branch; **prepared but not yet executed in Supabase Dev**.

It adds:
- `get_my_customer_appointments(integer,integer)`: authenticated customer's own appointments only, including service price/duration snapshots and branch name. Customer identity is derived from `auth.uid()`; pagination is bounded.
- `cancel_customer_booking(uuid)`: locks the matching appointment, verifies it belongs to the authenticated customer, permits only future `pending`/`confirmed` bookings, and changes status to `cancelled`. The future-time check uses `Asia/Kolkata` local time.

Both functions are SECURITY DEFINER with fixed search paths and authenticated-only execute ACLs. The migration does not change table grants, RLS policies, Storage, or existing appointment rows. It includes a preflight and one-cell ACL verification query.

The current frontend already calls these exact RPC names and parameter names. Runtime testing remains pending after the migration is executed in Dev.


## 14. Executable migration 03 successfully applied; migration 04 prepared (2026-12-31)

Migration 03 (`supabase/dev/03_customer_history_cancel_rpc.sql`) was successfully executed in Parlour-Saathi-Dev. Verification confirmed:
- `get_my_customer_appointments(integer,integer)` and `cancel_customer_booking(uuid)` are SECURITY DEFINER with fixed search paths.
- Authenticated execute only; anon and PUBLIC execute denied.
- No existing appointment rows, table grants, RLS policies, or Storage objects changed.

Migration 04 file: `supabase/dev/04_customer_booking_rpc.sql`.

Status: committed to the Dev integration branch; **prepared but not yet executed in Supabase Dev**.

It implements the frontend's existing `create_customer_booking` contract and returns the new appointment UUID. Server-side checks include:
- authenticated customer identity from `auth.uid()`;
- published parlour and active organization;
- 1–20 unique active services belonging to that branch;
- required name and valid 10-digit phone;
- future date/time in Asia/Kolkata;
- same-day duration, opening hours, and break validation;
- pending appointment plus price/duration snapshots from database service rows;
- existing database exclusion constraint to reject concurrent overlapping bookings.

Privacy safeguard: if the supplied phone already belongs to a guest customer row not linked to this authenticated user, the RPC rejects the booking rather than silently claiming that phone/history without OTP verification. Existing row is not modified. This is intentional until a verified phone-OTP/account-linking flow exists.

The migration has schema preflight, authenticated-only execute ACL, fixed search path, and one-cell verification. It does not alter table grants, RLS policies, Storage, or existing appointment rows. Apply only in Dev and inspect the verification output. The frontend already calls this exact RPC signature; end-to-end runtime test remains pending.

## 15. Executable migration 05 prepared — owner booking RPC (2026-12-31)

File: `supabase/dev/05_owner_booking_rpc.sql`.

Status: committed to the Dev integration branch and **successfully executed in Supabase Dev on 2026-12-31**. The one-cell verification confirmed SECURITY DEFINER, fixed search path, authenticated-only execute, anon/PUBLIC denied, and no changes to table grants, RLS policies, Storage, or existing appointment rows.

It implements the existing frontend contract:
`save_owner_booking(p_parlour_id,p_appointment_id,p_customer_name,p_customer_phone,p_appointment_date,p_start_time,p_end_time,p_total_amount,p_status,p_notes,p_services)`, returning JSON with appointment/customer IDs, status, and total.

Security and integrity controls:
- requires an authenticated user and an active organization or authorized branch membership (owner, manager, receptionist);
- locks and verifies an existing appointment belongs to the requested branch before update;
- derives customer records only within the selected branch and never accepts a client-supplied customer/user ID;
- validates service IDs against active services in that same branch; ignores client-submitted prices/durations and computes amount, duration, and service snapshots from database rows;
- validates future schedule, opening hours, break time, and same-day duration for new/changed bookings;
- relies on the existing `appointments_no_overlapping_bookings` exclusion constraint for concurrent collision protection;
- supports status-only owner actions while preserving historical service snapshots, including services deactivated after booking; prevents invalid status transitions and only permits completion after scheduled end time;
- rejects edits to completed/cancelled appointments.

The migration preflights the expected schema, authorization helpers, customer uniqueness, and overlap constraint. It grants execute to authenticated only, denies anon/PUBLIC, uses SECURITY DEFINER with fixed `search_path=pg_catalog, public, auth, pg_temp`, and returns one JSON verification cell. It does not change table grants, RLS policies, Storage, or existing appointment rows.

The frontend calls this exact RPC signature and JSON service payload shape. Browser/runtime tests remain pending; SQL verification does not by itself prove the mobile booking flow works end to end.


## 16. Owner context RPC and multi-branch frontend selection (2026-12-31)

The Dev frontend file `parlour_saathi_dev.html` was updated on branch `parlour-saathi-dev-rpc-integration` (commit `2fe41bb1f3e805b3296a2b778258f46dee5bbbac`).

Changes:
- Owner membership discovery now calls the existing authenticated `get_my_owner_context()` RPC instead of directly selecting from `parlour_members`.
- Organization owners/admins receive their active organization's branch list; direct branch memberships are included separately. Duplicate branch IDs are de-duplicated.
- A single available branch is selected automatically. Multiple branches display an explicit branch chooser; the app does not silently select the first branch.
- Suspended organizations and suspended branches are excluded from the selectable list. Every subsequent write RPC remains responsible for re-checking current authorization and branch scope.
- The selected branch ID and role are applied before owner state is hydrated, preventing a prior branch's local state from being reused for another branch.
- The owner-context RPC is informational only; it does not grant write access. No database migration or Supabase data change was made for this frontend update.

Static checks confirmed the old direct `parlour_members` query is absent from the frontend and the RPC call/branch-selection flow is present. This is not yet a browser/runtime test. Validate single-branch owner login, multi-branch selection, cancel behavior, and branch-specific state on Dev before moving on to other owner operations. Do not tighten table grants/RLS or merge the PR yet.


## 16. Executable migration 06 prepared — Owner operations RPCs and frontend migration (2026-12-31)

File: `supabase/dev/06_owner_operations_rpc.sql`.

Status: committed to `parlour-saathi-dev-rpc-integration`; **prepared but NOT yet executed in Supabase Dev**. Do not paste it into Production.

The migration creates nine SECURITY DEFINER functions with fixed `search_path=pg_catalog, public, auth, pg_temp`, revokes execution from PUBLIC/anon, and grants authenticated execution:
- `get_my_profile()` and `save_my_profile(text,text)` — caller's own profile only.
- `save_owner_parlour_settings(uuid,jsonb,text[],jsonb)` — allowlisted branch settings, optional own profile fields, and a validated seven-day business-hours upsert in one transaction. Organization owner/admin or branch owner authorization is checked server-side. It does not change publication status.
- `get_owner_parlour_data(uuid)` — branch-scoped Owner dashboard payload (parlour, hours, services, customers, appointments and service snapshots) for active organization owner/admin or authorized branch owner/manager/receptionist.
- `save_owner_service(...) and delete_owner_service(uuid,uuid)` — branch-scoped service writes; referenced services are deactivated so historical appointment snapshots remain intact.
- `upsert_branch_customer(uuid,text,text)` — branch-scoped customer upsert; does not link or change a customer's auth identity.
- `get_owner_publish_readiness(uuid)` and `publish_owner_parlour(uuid)` — server-side readiness and publish-time revalidation; no client-side readiness result is trusted as authorization.

The migration preflights all columns and existing helper functions used by these contracts. It changes no table grants, RLS policies, Storage objects, or existing rows. Its final verification returns one JSON cell.

Frontend file `parlour_saathi_dev.html` has been updated to use these RPCs for profile, Owner Settings, dashboard pull, service save/delete, customer upsert, publish readiness and publish. The onboarding extras path was also moved off direct `parlours` table reads/writes. A source scan after these edits found **zero literal direct PostgREST table calls** (`.from("table")`) in the reviewed Dev frontend. Logo file upload itself remains intentionally unavailable until the `parlour-logos` Storage bucket and branch-scoped Storage policies are designed and tested; no bucket or permissive policy was created.

The Dev Preview repository `ranjanikarrushikesh-afk/parlour-saathi-dev-preview` was synchronized from this Dev integration source while preserving its Dev-only Supabase URL, `manifest.webmanifest` reference, and disabled service-worker registration. The English tagline was corrected to `Your Parlour's Smart Partner!`; Marathi and Hindi tagline strings remain localized.

Important validation boundary: this is a code/static integration checkpoint only. Migration 06 has not yet been executed, and runtime tests against the four existing Dev identities have not yet been performed. Keep table grants/RLS unchanged until Migration 06 is executed and its one-cell verification succeeds, then run owner/customer regression tests. Do not recreate or reset any existing identity/data.


## 17. Executable migration 07 prepared — branch-scoped logo Storage (2026-12-31)

File: `supabase/dev/07_parlour_logo_storage.sql`.

Status: committed to the Dev integration branch; **prepared but NOT yet executed**. Apply only after Migration 06 succeeds in Parlour-Saathi-Dev.

The migration creates the `parlour-logos` bucket as a public business-asset bucket (2 MiB maximum; PNG/JPEG/WebP/GIF only), plus `can_manage_parlour_logo(text)`, a SECURITY DEFINER helper with fixed search path. Storage insert/delete policies require an authenticated active organization owner/admin or branch owner and enforce the exact branch UUID as the first object-path segment plus the generated `logo-...` filename pattern. There is no unrestricted authenticated upload/delete policy and no WhatsApp secret is involved. Existing Storage objects are not modified or deleted.

The onboarding retry path now uploads the logo, writes its public URL through `save_owner_parlour_settings`, and only then attempts removal of the previous branch logo. If Storage or the settings RPC fails, the retry item remains visible and the previous URL is not intentionally cleared.

This is still a prepared migration, not an applied one. Do not apply it before Migration 06 has passed verification. After both migrations, test upload, replacement, deletion, cross-branch denial, and public URL rendering on the existing Dev Owner account.


## 18. Executable migration 08 prepared — least-privilege browser table grants (2026-12-31)

File: `supabase/dev/08_revoke_browser_table_access.sql`.

Status: committed to the Dev integration branch; **prepared but NOT executed**. This migration is deliberately staged after 06 and 07 and after end-to-end browser tests. Do not run it yet.

The preflight verifies all 12 audited public tables exist, RLS is enabled on each, and the full required SECURITY DEFINER RPC/helper set from migrations 01–07 exists with the approved fixed search path. It then revokes direct table privileges from `PUBLIC`, `anon`, and `authenticated` on the 12 application tables. It does not alter service_role grants, RPC execute grants, RLS policies, Storage, or existing rows. The final one-cell verification checks that anon/authenticated have no direct SELECT/INSERT/UPDATE/DELETE/TRUNCATE/REFERENCES/TRIGGER privileges and PUBLIC has no direct table privileges.

Reason for staging: the current Dev frontend source scan found no literal direct PostgREST table calls; all browser data operations are now routed through RPCs. Nevertheless, this grant lockdown must wait until migrations 06/07 execute and existing Owner/Customer accounts pass browser regression and negative cross-branch authorization tests. This file is a prepared security step, not authorization to apply it prematurely.


## 19. Current-state reconciliation — supersedes earlier status snapshots (2026-12-31)

The numbered sections above preserve historical checkpoints and some status statements are no longer current. Use the following verified current state and the authoritative `supabase/dev/README.md` execution ledger:

- Migrations 01–07 have been executed in Parlour-Saathi-Dev. Migration 06 was executed as 06a/06b/06c; the old monolithic 06 file is superseded. Migration 07 Storage was executed. Migrations 09 and 10 are prepared but NOT executed. Migration 08 is NOT executed and remains blocked pending 09/10 plus browser and negative authorization regressions.
- The onboarding RPC and its creator trigger source have now been recovered and committed in `supabase/dev/12_onboarding_foundation.sql`. This is not approval to execute it against populated Dev or Production. Full fresh-project reproducibility is not yet established because base schema and all prerequisites are not yet a complete ordered migration path.
- Current frontend source does have organization-aware branch discovery, saved-branch restoration, and a header branch switcher. However, contrary to the earlier Section 16 statement, current `getMyOwnerContext()` falls back to the first authorized branch if no saved/current branch is available; the legacy resolver comment says auto-select only for one branch, so comment and behavior are inconsistent. An explicit first-time branch chooser is therefore NOT verified as implemented.
- No owner-facing add/create-branch workflow or branch-creation RPC was found. Branch discovery/switching is implemented; branch provisioning and organization/branch membership administration remain outstanding.
- Migration 09's proposed dashboard RPC explicitly denies the receptionist role while preserving owner, org_owner, org_admin and branch-manager access; its full dashboard payload includes customer phone data, so do not re-enable receptionist access until a separately scoped RPC/UI is implemented and tested.

This reconciliation is a source/documentation correction only. No Supabase SQL was executed and no Dev or Production data changed.
