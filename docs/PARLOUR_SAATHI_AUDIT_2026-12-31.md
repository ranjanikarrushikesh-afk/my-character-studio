# Parlour Saathi — Audit checkpoint (2026-12-31)

Scope: Dev source branch and Dev Preview only. Production project/database was not changed. This file records verified source/deployment facts separately from database actions that still require execution.

## Verified fixes

- Customer date parsing: corrected an over-escaped ISO date regex in `getCustomerSettingsForDate`; invalid regex previously prevented weekday resolution. Source commit: `bf33ce120f549d99a7da1a517b82cc2a5a77b971`.
- Customer slot policy in UI: customer calendar and booking modal now use published parlour `default_duration`, `slots`, and `auto_generate_slots`; closed/missing business-hours data fails closed.
- Owner slot interval: generated owner slots use configured default duration rather than a hard-coded 30 minutes.
- Owner branch switching: queue one fresh data pull if a branch changes while the previous owner refresh is still in flight.
- Organization roles: organization owner/admin role now takes precedence over a lower branch membership when building the authorized branch list.
- GitHub Pages Preview workflow: clean any prior canonical `github-pages` artifact from the same workflow run before uploading, preventing duplicate-artifact deploy failures.
- Migration 08 preflight: accepts both approved fixed search paths used by the audited SECURITY DEFINER RPCs and requires the receptionist restriction plus customer slot-policy migration.
- Migration 10: prepared a replacement customer booking RPC that validates configured slots, blocks bookings when auto-generation is off and no slots exist, and validates generated-slot interval when appropriate. Includes parser self-tests and a one-cell verification result.

## Deployment verification

- Preview repository: `ranjanikarrushikesh-afk/parlour-saathi-dev-preview`.
- Preview URL: https://ranjanikarrushikesh-afk.github.io/parlour-saathi-dev-preview/
- Latest audited source HTML blob: `0de6f5599a809389e775c17e354cc7636fe4c6de`.
- Preview HTML is an exact match after the documented Preview-only transform (manifest path and service-worker registration).
- Preview workflow run #31 (`52981673859`) completed successfully; its Validate inline JavaScript, Configure Pages, artifact cleanup, upload, and Deploy steps all succeeded. Exactly one `github-pages` artifact was produced.
- Static scan: zero direct PostgREST `.from("table")` calls to the 12 application tables; Dev URL is hardlocked; Preview has no service-worker registration.

## Database execution state

- Migrations 01–07: previously executed successfully in Parlour-Saathi-Dev; preserve all rows and accounts.
- Migration 09 (`09_restrict_receptionist_dashboard_data.sql`): prepared, NOT executed.
- Migration 10 (`10_customer_booking_slot_policy.sql`): prepared, NOT executed.
- Migration 08 (`08_revoke_browser_table_access.sql`): NOT executed. Do not run until 09 and 10 are executed, Owner and Customer browser regressions pass, and negative cross-branch authorization tests pass.
- Migration 08 preflight now accepts the two approved fixed search paths; it also checks the owner dashboard no longer grants receptionist access and the customer booking RPC contains the server-side slot policy.
- The exact source for existing `create_parlour_onboarding_v1(...)` is still not tracked in this repository. Recover its exact Dev definition before claiming the SQL folder is a reproducible fresh-project migration set. Do not recreate or rerun it against existing Dev data.

## Previously verified user-facing regression

- Owner booking creation, Supabase sync, list retrieval, browser refresh, and persistence passed on the OP15R test flow. Do not ask the user to repeat this test.

## Still open / not fully verified

- Onboarding-to-Settings end-to-end mapping for a fresh branch using 10:30–20:00, 14:00–15:00 break, Sunday + Wednesday holidays, 45-minute default duration, Auto-Generate ON remains unverified. The source sends these fields through the onboarding RPC and settings RPC, but the exact existing onboarding function definition is not tracked and no new end-to-end test has been run. The 2026-12-27 weekly-holiday Settings save itself was verified: Sunday persisted as closed.
- Services-screen brand-header disappearance remains unresolved; source CSS has no Services-specific header hide rule, so do not apply a speculative CSS change.
- WhatsApp Cloud API automation is not connected. The current Receptionist tab is a clearly labelled preview/configuration experience; automatic inbound replies, confirmed booking notifications, and reminders are not live.
- Multi-organization branch discovery/switching exists in source, but there is no user-facing create/add-branch workflow in this Dev HTML. Do not describe full multi-branch management as complete.
- Platform Admin is a future/demo preview, not a production-secure platform-admin identity/workflow.
- Migration 09 removes receptionist access to the full owner dashboard payload; a dedicated limited receptionist read RPC/UI is still needed before receptionist product workflows can be considered complete.

## Safety / continuity

- All code commits remain on `parlour-saathi-dev-rpc-integration`; Preview changes remain in the separate Preview repository.
- Never reset/recreate Dev users, organizations, parlours, bookings, or other existing data.
- Never execute these Dev SQL files against Production.
- Do not merge the open draft PR until the remaining database and regression gates pass.


## Slot interval consistency fix (2026-12-31)

- Frontend `buildSlotsFromWindow` now clamps `defaultDuration` to 5–720 minutes, matching Migration 10's trusted server-side generated-slot interval. Previously the frontend silently clamped to 15–60 minutes, which could make displayed slots disagree with server validation for configured durations outside that range.
- Dev source commit: `0f6bc878ae005dca53f5a37360812e0dfacc9e1d`.
- Preview synced in commit `ee82cdc718841da2516b94b5c350c07ab7acc70a`; workflow run #32 (`52984234638`) succeeded, including inline JavaScript validation and GitHub Pages deployment. Exactly one `github-pages` artifact was produced.
- Preview `index.html` was verified byte-for-byte equal to the Dev source after the two documented Preview-only transforms (manifest path and removal of service-worker registration).
- This is a frontend/source + Preview change only. It does not execute Migration 10 or change either Supabase database.


## Latest continuation verification (2026-12-31)

- Follow-up audit found a frontend/server slot interval mismatch: `buildSlotsFromWindow` previously clamped generated intervals to 15–60 minutes, while the trusted Migration 10 policy uses 5–720 minutes. Updated the frontend clamp to 5–720 to match the database policy exactly.
- Dev source commit: `0f6bc878ae005dca53f5a37360812e0dfacc9e1d`; source HTML blob: `cbdb016fa12aa0d77ceec62fcf6d469dd7b907c5`.
- Preview commit: `ee82cdc718841da2516b94b5c350c07ab7acc70a`; Preview HTML blob: `ac4b92e983646731a68801d196a55e6efcf76749`.
- Preview workflow run #32 (`52984234638`) completed successfully. Inline JavaScript validation, Pages configuration, artifact cleanup, upload, and deployment all succeeded. Exactly one `github-pages` artifact was produced.
- Re-fetched both HTML files and verified exact byte-for-byte equality after the two documented Preview-only transforms (manifest path and removal of source service-worker registration). Preview has no service-worker registration and references `./manifest.webmanifest`.
- Re-inspected `getNextBookableDateISO` and `AvailabilityService.getAvailableSlots`: both reject candidate slots that overlap the configured break or exceed closing time for the selected service duration. No further change was needed in that path.
- This remains a source/Preview-only change. Migrations 09 and 10 remain prepared but NOT executed; Migration 08 remains blocked. No Supabase database was changed.


## Migration preflight hardening (2026-12-31)

- Migration 09 now preflights both `has_parlour_role(uuid,text[])` and `has_organization_role(uuid,text[])` before replacing the owner dashboard RPC.
- Migration 10 now preflights the `organizations` table, existing customer booking RPC signature, and both authorization helper functions. Its transactional post-create verification aborts unless the replacement booking RPC is SECURITY DEFINER with the approved fixed search_path, authenticated-only execute permission, and the private slot parser has no anon/authenticated/PUBLIC execute permission.
- Current Migration 09 blob: `bc40394e99a366ce4efb1344803d72ee8fbeee98`; current Migration 10 blob: `00763c528f59a4df119f5c22a63206bbe06bead5`.
- These are SQL source hardening changes only; neither migration has been executed in Dev or Production.


## Owner duration input bounds (2026-12-31)

- The onboarding and Settings duration inputs now declare `max=720`; both submit/save paths clamp values to the database-accepted 15–720 minute range. This prevents a manually entered oversized value from producing a generated slot list that saves locally but is rejected by `save_owner_parlour_settings`.
- Dev source commit: `1dbc610a86a7fbf6a9221b8baa056d702e4cd961`; source HTML blob: `7bed387ad3f139445617cbca2d4f0cca0f965c30`.
- Preview commit: `28ecb6cdfc2c7c44b4b9996034f84015d5c3d7bb`; workflow run #33 (`52985107289`) completed successfully. JavaScript validation and Pages deployment passed; exactly one `github-pages` artifact was produced. Preview was verified byte-for-byte equal to Dev source after the two documented Preview-only transforms.
- Added `supabase/dev/11_read_only_onboarding_rpc_definition.sql`, a single-cell, read-only query to recover the existing onboarding RPC definition and security metadata. It is not a migration and performs no writes.
- No Supabase database was changed; Migrations 09 and 10 remain prepared but not executed, and Migration 08 remains blocked.


## Onboarding source recovery checkpoint (2026-12-31)

- Recovered the exact Dev definition of `create_parlour_onboarding_v1(text,text,text,text,text,text,text,text,double precision,double precision,jsonb)` using the read-only catalog diagnostic. Verified owner `postgres`, `SECURITY DEFINER`, fixed search_path `pg_catalog, public, auth, pg_temp`, authenticated execute true, anon/PUBLIC execute false.
- Recovered `add_parlour_creator()` and the enabled `after_parlour_created` trigger. Verified owner `postgres`, language `plpgsql`, `SECURITY DEFINER`, fixed search_path `pg_catalog, public, pg_temp`, and anon/authenticated/PUBLIC execute false. The trigger inserts `(NEW.id, NEW.created_by, 'owner')` into `public.parlour_members`.
- Added `supabase/dev/12_onboarding_foundation.sql` as a source-recovery artifact, including both functions, trigger definition, grants, preflight and postcondition checks. Added an explicit README warning: do not execute this against populated Dev or Production. This does not establish that all base-schema DDL is reproducible for a brand-new project.
- Follow-up static review corrected PUBLIC ACL verification to inspect ACL grantee OID 0 rather than treating `public` as a database role.
- GitHub commits: onboarding source `a70a0d08fa2c3151ef15ac5e32998f945be0d037`; ACL verification correction `2a54b43071b2dce2e6ad80d0ce6ea40d9f4fed20`; README `59eae03345f27f2c78b75c7188e62a3943c3cd0f`.
- No SQL was executed in Supabase. No Dev or Production database state changed. Migrations 09 and 10 remain unexecuted; Migration 08 remains blocked.


## Onboarding frontend-to-database mapping review (2026-12-31)

- Frontend `createOwnerParlourWithOnboarding` calls the recovered RPC with all 11 named arguments and derives the authenticated user from the active Supabase session; it does not send a client-selected `created_by` or membership role.
- The frontend creates exactly seven weekly-hours objects for day indexes 0–6. Selected holidays become `is_open=false` with null opening/closing/break times; open days carry the selected opening, closing and break times. This matches the SQL RPC's seven-unique-day validation and storage mapping.
- The RPC creates the profile, organization, draft branch, trigger-created branch-owner membership, organization-owner membership, and seven business-hour rows in one PostgreSQL transaction. The client then verifies success and resolves capabilities.
- Default slot duration, auto-generation preference, generated slots, WhatsApp number and optional logo are handled after core onboarding by the settings RPC / Storage path. Failures are surfaced as a partial-save state with retry; they are not part of the core onboarding transaction. Logo Storage cannot participate in the SQL transaction.
- Remote owner hydration separately reads `businessHours` and maps per-day opening/closing/break values and weekly holidays into Settings. Thus weekly business hours are not dependent on the browser's local-only onboarding state.
- This is source-level mapping review only; it is not a new end-to-end onboarding test. Do not claim the complete onboarding-to-Settings flow has passed on a newly created account until a controlled Dev test is run.


## Multi-branch onboarding boundary

- The recovered `create_parlour_onboarding_v1` is a first-organization/first-branch onboarding RPC, not an add-branch RPC. It counts active owner memberships for the authenticated user; more than one raises a manual-review exception. One existing owner membership is accepted only as an exact idempotent replay of the same owner profile, organization/parlour details, and all seven business-hour rows. A different branch payload is deliberately rejected.
- Therefore, do not use this onboarding RPC to add another branch to an existing organization or to onboard another organization for the same account. A separate, explicitly authorized organization/branch creation workflow and UI is still required for the multi-branch SaaS vision.
- `save_owner_parlour_settings` confirms that `defaultDuration`, `autoGenerateSlots`, and `slots` are stored on the branch, while the onboarding RPC itself atomically stores weekly business hours. The frontend calls this settings RPC for those additional settings after core onboarding and surfaces retryable partial-save failures.


## Multi-branch source review correction (2026-12-31)

- Corrected an obsolete statement in `PARLOUR_SAATHI_SECURITY_MIGRATION_DRAFT.md`: current Dev frontend is not limited to one branch. `get_my_owner_context()` returns active organization memberships with their branches and direct active branch memberships; the frontend filters suspended entities, builds an authorized branch list, persists/restores the selected branch, and shows a header branch switcher when more than one branch is available.
- Organization-level `org_owner` / `org_admin` roles are represented across branches in their active organization; direct branch memberships are included only when the user has no active organization membership for that branch. Every write RPC remains responsible for independent server-side authorization.
- Source scan found no owner-facing create/add-branch workflow or branch-creation RPC in the current frontend/migration set. The onboarding RPC creates only the first organization and first branch. Thus branch context discovery/switching exists, but branch provisioning and organization membership administration remain incomplete.
- Initial branch selection currently restores the saved branch, otherwise falls back to the first authorized branch. The legacy resolver comment says “only when exactly one” but implementation falls back to the first branch when more than one exists; treat explicit first-time multi-branch selection and comment/behavior alignment as a follow-up UX item, not as a completed acceptance test.
- No database was modified during this review.

- Follow-up hardening commit `d33968541ae286ab49a3bb3e84b32715ae9f8501` added exact fixed-search_path and postgres-owner postcondition checks for both recovered SECURITY DEFINER functions in `12_onboarding_foundation.sql`. Static re-fetch verified the checks are present. No SQL execution occurred.
- Corrected stale migration README status text in commit `88dc4c946a14803793aa6cef6c9bd8e1b1522777`. Corrected the security draft's old single-branch assumption in `f517a14595b918d1ac0f3076969cd9033800643f`, then added current-state reconciliation in `6d5b9ad0c5095c3af9287665fea7d06ce3892d31`. Multi-branch audit details recorded in `6a8c62c9254667ed711b810e8f8273d5e02e426c`.


## Customer marketplace and WhatsApp source audit (2026-12-31)

### Customer marketplace — implemented foundation
- Public discovery calls `list_public_parlours_v2`, which returns only published branches in active organizations and a limited public location/name field set. It does not expose appointment/customer data.
- The customer client can search by name/address/area/city, request browser geolocation, compute Haversine distance, sort by distance, and apply client-side 2/5/10/25 km filters. Coordinates missing from a branch mean it cannot qualify for a radius-filtered result.
- Selecting a branch loads a public allowlisted catalogue (business contact/address/location, active services/prices/durations, business hours and slot configuration). Public reviews are fetched separately and only approved reviews are displayed; submission is tied server-side to the authenticated customer's completed appointment and moderation remains pending.
- For the selected branch/date, the client fetches busy intervals only (start/end, no appointment IDs or personal data), combines them with published business hours, break times, and configured/generated slots, and submits through `create_customer_booking`. The server independently validates published/active branch, active same-branch services, customer identity, date/time, hours/break, configured slot policy and overlap constraint. Client availability is therefore a convenience; server RPC remains authoritative.

### Marketplace gaps against the agreed product vision
- No cross-parlour availability search or automatic nearby alternative recommendation was found. If a chosen parlour/date/time is unavailable, the customer currently sees a slot/error state for that selected parlour; the app does not automatically find nearby branches with that same requested slot, compare reviews/availability, or offer a one-tap alternative booking.
- Directory cards do not have rating data until a branch's reviews are separately fetched; there is no evidence of a preloaded/ranked review summary in the public directory RPC. The card's phone CTA is conditionally rendered, but `listPublicParlours()` does not map a phone field; the detail catalogue does include a public contact phone. This is a minor UI/data-contract mismatch to fix or remove from the card.
- Location filtering is client-side after fetching paginated directory results (up to 10 pages × 100 entries), not a server-side geo query. Branches without coordinates are excluded when a radius is selected. Add server-side geospatial filtering/indexing when marketplace scale warrants it.
- This is source review, not a live multi-parlour marketplace end-to-end test.

### WhatsApp — manual click-to-chat only; no Cloud API automation
- Source sets `WhatsAppService.cloudApiConnected = false`; `sendViaCloudAPI()` is a stub that always returns `sent:false` with manual `wa.me` mode.
- Templates are interpolated locally, copied to clipboard, or opened through `https://wa.me/91...`; the UI explicitly tells the owner to review and send manually. Phone Number ID and Business Account ID fields are stored as local metadata only; they are not used to authenticate or send API requests.
- No Cloud API request client, server Edge Function, webhook endpoint/signature verification, message-status callback handling, durable outbound queue, opt-in/consent record, template approval/sending flow, or scheduled reminder worker was found in the reviewed frontend/source set. No automatic booking confirmation, owner notification, appointment reminder, or follow-up can currently be claimed.
- Before implementation, design a server-side Meta integration with secrets stored only server-side, per-organization/per-branch connection ownership, webhook verification, opt-in/consent and template governance, idempotent event processing, retry/dead-letter handling, message audit/status tracking, and scheduled reminders. Never store access tokens in browser localStorage or expose them to frontend code.

No source code or database behavior was changed in this audit section; documentation only. No SQL was executed.



## Database security and authorization source audit (2026-12-31)

### High-priority active-state finding — Migration 09 is still pending
- The currently executed Migration 06 implementation of `get_owner_parlour_data(uuid)` is SECURITY DEFINER and returns full branch-scoped `parlours`, `business_hours`, `services`, `customers`, `appointments`, and `appointment_services` JSON payloads. This includes customer phone data and appointment notes.
- Its current authorization permits `owner`, `manager`, and `receptionist` branch roles, plus active organization owner/admin roles via the helper. It checks that the branch is not suspended, but does not join/check `organizations.status='active'`.
- Migration 09 is prepared but NOT executed in Dev. Therefore, until it is executed and verified, a receptionist with an active branch membership can still call the broad dashboard RPC directly, even if the frontend hides the receptionist route. A branch in a suspended organization may also pass this current RPC's branch-status check.
- Migration 09 source removes receptionist from this broad RPC and requires an active organization. This is the required first remediation, but do not execute it until the prepared SQL is re-reviewed against live Dev state and the planned regression gates are ready. A dedicated limited receptionist read RPC/UI is still required before restoring receptionist dashboard access.
- Severity: HIGH for role-based overexposure through the authenticated RPC; this is not evidence of anonymous/public exposure. No customer data was queried or disclosed during this source audit.

### Source-level authorization checks that passed review
- Customer appointment history and cancellation derive identity from `auth.uid()`; both accept either the appointment's `customer_user_id` or a customer row whose `user_id` matches the caller and whose `parlour_id` matches that appointment. Cancellation locks the matching appointment row, permits only pending/confirmed future appointments, and updates only the located appointment.
- Customer booking derives the user from `auth.uid()`, requires authentication, checks a published branch and active organization (while preserving legacy organization-null branches), validates active services against the selected branch, derives amount/duration from database service rows, checks opening hours/break/configured slots, and relies on the overlap exclusion constraint. Existing guest phone records are not silently linked to a new account.
- Review submission derives customer identity from `auth.uid()`, requires a completed appointment at the supplied same branch owned by that user, and inserts `is_approved=false`. Public reviews return only approved rows and omit customer identity and appointment IDs.
- Owner booking derives the actor from `auth.uid()`, requires an active organization and non-suspended branch, checks organization owner/admin or branch owner/manager/receptionist role, validates service IDs against the same branch and active catalogue, calculates price/duration from database rows, and locks an existing appointment within the selected branch before editing. Customer linkage is resolved within that branch; client input cannot set `customers.user_id`.
- Owner settings, service, customer-upsert and publishing RPCs each perform server-side branch/organization role checks; service/customer/appointment operations are branch-scoped. Organization owner/admin roles are intentionally accepted for branches in their organization.
- Public catalogue and busy-slot RPCs are limited to published branches in active organizations; busy-slot output contains only start/end intervals, not appointment IDs or customer details.
- SECURITY DEFINER functions reviewed in migrations 01–10 consistently specify fixed search paths. The customer booking slot parser in Migration 10 is revoked from PUBLIC, anon and authenticated; the customer booking RPC is granted to authenticated only. The reviewed RPC grants generally revoke PUBLIC/anon and grant the intended browser role.

### Important limits and items not yet proven
- The definitions and ACLs of the pre-existing authorization helpers `has_parlour_role(uuid,text[])`, `has_organization_role(uuid,text[])`, `is_parlour_member(uuid)`, `is_organization_member(uuid)`, and `has_parlour_access(uuid)` are not included in the tracked migration source. Their exact Dev definitions, owners, fixed search paths, execute ACLs, and treatment of inactive memberships/suspended organizations could not be independently verified from GitHub source. Migration preflights only check that the two role helpers exist; existence is not proof of correct semantics.
- The full migration history is not a self-contained fresh-project schema: base table/constraint DDL and helper-function source are still not fully represented in the ordered migration set. Do not claim fresh-project reproducibility.
- Static review does not prove runtime behavior under forged IDs, concurrent requests, role changes during transactions, or the actual live Dev helper definitions. No SQL or browser regression was executed as part of this audit.
- Migration 05 allows receptionists to invoke the booking-write RPC directly for branch bookings. This is separate from the broad dashboard read issue; retain or narrow that permission only after confirming the intended receptionist product capability and testing status transitions. The full dashboard restriction in Migration 09 does not itself revoke this booking-write permission.
- Migration 08 remains blocked. It must not run until Migration 09 and 10 are executed and verified in Dev, owner/customer flows pass, and negative cross-organization/cross-branch tests demonstrate that foreign IDs and inactive memberships cannot access or mutate data.

### Required next regression gates
1. Recover and inspect the exact live Dev definitions/ACLs for all authorization helpers; verify inactive memberships deny access and organization/branch suspension is enforced where required.
2. Verify Migration 09's postconditions and confirm receptionist cannot read the full dashboard RPC directly; confirm owner, org_owner, org_admin and branch manager retain only their intended branch/organization scope.
3. Test forged foreign-branch appointment, customer, service, review and parlour IDs against every relevant RPC; all must fail without changing rows.
4. Test customer A cannot list, review, cancel or book against customer B's records; test guest phone collisions cannot claim an existing customer record.
5. Test receptionist and staff separately for dashboard reads, booking writes, service/settings/publishing writes; assert only explicitly intended capabilities succeed.
6. Only after Migration 09/10 and these tests pass, reconsider Migration 08's browser-table privilege revocation and run owner/customer regression against the restricted RPC-only data path.

This section is a static source audit and documentation update only. It does not execute SQL, change Dev/Production data, modify frontend behavior, or authorize merging PR #1.


## Live Dev authorization-helper verification (2027-01-01)

- User ran `supabase/dev/13_read_only_authorization_helpers.sql` in Parlour-Saathi-Dev and returned the complete one-cell JSON result. It reports database `postgres`, all five expected helpers present (`missing_helpers=[]`), and `write_performed=false`.
- All five functions are owned by `postgres`, use SQL language, are `STABLE SECURITY DEFINER`, and set the fixed search_path `pg_catalog, public, pg_temp`.
- Execute ACLs are explicitly present for `postgres`, `authenticated`, and `service_role`; no PUBLIC or anon execute grant is present. Runtime privilege checks confirm `anon_execute=false` and `authenticated_execute=true` for each helper. (Service role execute is true.)
- `has_organization_role(uuid,text[])` and `is_organization_member(uuid)` require a matching `organization_members` row for `auth.uid()` with `is_active=true`; the role helper also checks the supplied allowed-role array.
- `has_parlour_role(uuid,text[])` and `is_parlour_member(uuid)` require a matching `parlour_members` row for `auth.uid()` with `is_active=true`; the role helper also checks the supplied allowed-role array.
- `has_parlour_access(uuid)` finds the branch and allows either an active organization membership with role `org_owner` or `org_admin`, or any active direct membership in that branch.
- These helper definitions do not themselves check `organizations.status` or `parlours.is_suspended` (or equivalent branch status). Therefore, each SECURITY DEFINER RPC relying on them must independently enforce the relevant organization/branch lifecycle status. This is consistent with the prior source finding that the current Migration 06 owner-dashboard RPC checks branch suspension but not active organization status; Migration 09 is still required and remains unexecuted.
- The helper SQL definitions contain no dynamic SQL and use schema-qualified application tables. Their fixed search_path and ACL posture are positive findings; they do not by themselves prove all callers are correctly scoped.
- This verifies live Dev helper definitions/metadata only. No membership rows or customer records were queried, no RPC authorization behavior was exercised, no SQL writes occurred, and Production was not accessed or changed.
- Remaining runtime gates: inspect each caller's explicit organization/branch status predicates; test inactive organization/branch memberships and suspended organization/branch cases; test forged cross-tenant IDs and role-specific RPC access. Migration 09 and 10 remain unexecuted; Migration 08 remains blocked.


## RPC lifecycle and tenant-scope follow-up source audit (2027-01-01)

- Re-reviewed migrations 01–06 and prepared Migration 09/10 against the live helper semantics returned by the user. This was a GitHub source review only; no database query or write was performed during this pass.
- Public discovery, public branch catalogue, public busy-slot reads, public review reads, and customer booking all require a published branch and either an active organization or a legacy organization-null branch. Customer booking in Migration 10 preserves this lifecycle gate and independently checks same-branch active services, hours, break, configured/generated slots and overlap.
- Owner booking (Migration 05), owner settings (06a), service save/delete and branch-customer upsert (06b), and publishing-readiness (06c) each join the branch's organization with `organizations.status='active'` and reject a branch whose status is `suspended` before performing their scoped operation.
- The owner dashboard read in executed Migration 06a is the known exception: it rejects suspended branches but does not require active organization status and includes receptionist in the broad customer/appointment payload. Prepared Migration 09 fixes both predicates and removes receptionist from this broad read. It is still NOT executed.
- Publishing uses a two-stage check: `publish_owner_parlour` locks and checks the branch state/role, then calls `get_owner_publish_readiness`, which independently requires active organization and non-suspended branch before the publish update. This is present in source; no live authorization behavior has been exercised.
- `get_my_owner_context()` returns the caller's own active organization and direct branch memberships, including organization/branch status metadata. It does not itself filter suspended organizations/branches; the reviewed frontend filters suspended entities before presenting authorized branch choices. This RPC returns membership/context metadata only, not customer or appointment payloads. All subsequent write RPCs must continue to re-check role and lifecycle status server-side.
- Role boundaries in source: branch manager may manage services and access owner dashboard; receptionist may upsert branch customers and save owner bookings, but is removed from the broad dashboard only by pending Migration 09. Settings, publish readiness and publishing are restricted to branch owner or organization owner/admin. Receptionist booking-write and customer-upsert permissions remain a product/security policy decision to confirm with negative and positive role tests; do not silently revoke them as part of Migration 09.
- The reviewed public/customer/owner RPC definitions use fixed search_path and derive customer/owner identity from `auth.uid()` where required. The source review does not prove live grants for every function, runtime row-level isolation under forged IDs, concurrent role changes, or the state of functions not represented in these migration files.
- No new broad lifecycle bypass was identified in the reviewed owner write RPCs beyond the already documented Migration 06 dashboard exception. Remaining gates are runtime tests for inactive memberships, suspended organization/branch, cross-tenant IDs, and each role's allowed operations. Migrations 09 and 10 remain unexecuted; Migration 08 remains blocked.

## Migration 09/10 preflight and postcondition hardening (2027-01-01)

The Dev-only SQL sources were updated on branch `parlour-saathi-dev-rpc-integration` after a full source review. No SQL was executed against Dev or Production.

- Migration 09 now preflights the existing `get_owner_parlour_data(uuid)` RPC owner (`postgres`), JSONB return type, SECURITY DEFINER property, and fixed search_path before replacement. Its postcondition checks those properties again, verifies authenticated/service_role execution while denying anon and PUBLIC execution, and confirms the organization/branch lifecycle and role helper checks remain in the function definition.
- Migration 10 now preflights the existing customer booking RPC owner (`postgres`), UUID return type, SECURITY DEFINER property, and fixed search_path. It also requires the existing appointment overlap exclusion constraint to be validated. Its postcondition rechecks owner/return type, SECURITY DEFINER/search_path, authenticated-only browser execution, no anon/PUBLIC execution, and private parser ACLs.
- Existing slot parser self-tests remain in place. Migration 10 still relies on the existing exclusion constraint to reject concurrent overlapping appointment inserts; no constraint or table data is modified.
- These are source-level safeguards only. They do not prove runtime authorization, customer booking behaviour, cross-branch isolation, or that the live Dev schema matches the preflight. Dev execution remains pending explicit next-step instructions and regression tests. Production remains untouched.

Updated files:
- `supabase/dev/09_restrict_receptionist_dashboard_data.sql`
- `supabase/dev/10_customer_booking_slot_policy.sql`

## Read-only live preflight query for Migrations 09/10 (2027-01-01)

Added `supabase/dev/14_read_only_migration_09_10_preflight.sql` (commit `d37444b41c4531e116a5fd8241a9db30d4465151`). It returns a single JSON cell describing the live Dev dashboard/booking RPC owner, return type, SECURITY DEFINER, search_path and execute ACLs; required role helpers; the validated appointment overlap constraint definition; and slot-setting column types. It performs no writes or schema changes. The user has not yet run this query; its result is the next evidence gate before deciding whether Migration 09/10 are safe to execute in Dev.
