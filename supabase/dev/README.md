# Parlour Saathi — Dev database change log

**Scope:** `Parlour-Saathi-Dev` only. Never run these files against Production (`Parlour-Saathi`).

## Historical execution snapshot (2026-12-31; newer verified state is recorded below)

- `01_safe_read_rpc_foundation.sql` — executed.
- `02_review_security_rpc.sql` — executed.
- `03_customer_history_cancel_rpc.sql` — executed.
- `04_customer_booking_rpc.sql` — executed.
- `05_owner_booking_rpc.sql` — executed.
- Migration 06 — executed as the three authoritative files `06a`, `06b`, and `06c`.
- `07_parlour_logo_storage.sql` — executed.
- Migration 09 was subsequently executed in Dev on 2027-01-02 as part of `09_22_owner_manager_workspace.sql`; see the current state reconciliation below.
- `10_customer_booking_slot_policy.sql` — executed in Dev. It enforces configured manual slots, disabled auto-generation, and the configured generated-slot interval inside the trusted customer booking RPC; frontend-only filtering is not relied on.

- Migration 09 preflight also verifies the branch-role and organization-role authorization helper functions exist.
- Migration 10 preflight verifies the organizations table and both authorization helpers; its post-create verification now aborts the transaction unless the booking RPC is SECURITY DEFINER with the approved fixed search_path, authenticated-only execute permissions, and the private slot parser has no browser/PUBLIC execute permission.

- `08_revoke_browser_table_access.sql` — **NOT executed**. It remains blocked until Migrations 09, 10, 18 and 19, Owner and Customer browser regression, and negative cross-branch authorization tests pass. Its preflight and revoke/verification lists include `customer_accounts`; it checks registered Customer gates for booking, history, cancellation and review submission before revoking direct browser-role table access.


- `11_read_only_onboarding_rpc_definition.sql` — read-only, one-cell diagnostic to recover the exact existing `create_parlour_onboarding_v1(...)` definition and its security metadata. Run only in Dev; it performs no writes. This is needed because the function's original CREATE FUNCTION source is not yet tracked.
- `12_onboarding_foundation.sql` — recovered source for `create_parlour_onboarding_v1(...)`, `add_parlour_creator()`, and the `after_parlour_created` trigger. Source was recovered read-only from Dev on 2026-12-31. It includes authenticated-only onboarding RPC ACL, a non-browser-executable trigger function, fixed search paths, preflight and postcondition checks. This is a source-recovery artifact for controlled fresh-project reconstruction; **do not execute it against the existing populated Dev database or Production**. The surrounding base-schema DDL and all fresh-project prerequisites still require a separate completeness audit.

## Important migration notes

- `18_registered_customer_booking_enforcement.sql` — subsequently executed and verified in Dev on 2027-01-02; it requires a registered `customer_accounts` row and derives booking identity from that account. Customer1 is registered; Customer2 remains unregistered and should be denied at the database boundary.

- `19_registered_customer_history_review_enforcement.sql` — subsequently executed and verified in Dev on 2027-01-02; registered-customer history, cancellation and review protections are active.
- `21_optional_booking_cancellation_reason.sql` — subsequently executed successfully in Dev on 2027-01-02 (user-confirmed).


- `06_owner_operations_rpc.sql` is superseded and intentionally a no-op. Do not execute the old monolithic bundle. Use only `06a_owner_profile_settings_dashboard.sql`, `06b_owner_services_customers.sql`, and `06c_owner_publishing_permissions.sql`.
- `00_read_only_preflight.sql` and `01_remaining_inputs_read_only.sql` are diagnostic/read-only scripts, not schema migrations.
- `create_parlour_onboarding_v1(text,text,text,text,text,text,text,text,double precision,double precision,jsonb)` exists in Dev and was previously executed and functionally tested for idempotent retry. Its exact source, `add_parlour_creator()` trigger function, and `after_parlour_created` trigger have now been recovered and committed in `12_onboarding_foundation.sql`. That file is a controlled source-recovery artifact, **not approved to execute against populated Dev or Production**. Full fresh-project reproducibility remains unproven until the base schema, helper functions, trigger prerequisites, and all migrations are audited as one ordered install path.
- Do not run every SQL file in this directory as a batch. Follow the explicit execution state above.
- Preserve all existing Dev Auth users, organizations, parlours, bookings, and data. No reset or recreation.


## Slot interval consistency fix (2026-12-31)

- Frontend `buildSlotsFromWindow` now clamps `defaultDuration` to 5–720 minutes, matching Migration 10's trusted server-side generated-slot interval. Previously the frontend silently clamped to 15–60 minutes, which could make displayed slots disagree with server validation for configured durations outside that range.
- Dev source commit: `0f6bc878ae005dca53f5a37360812e0dfacc9e1d`.
- Preview synced in commit `ee82cdc718841da2516b94b5c350c07ab7acc70a`; workflow run #32 (`52984234638`) succeeded, including inline JavaScript validation and GitHub Pages deployment. Exactly one `github-pages` artifact was produced.
- Preview `index.html` was verified byte-for-byte equal to the Dev source after the two documented Preview-only transforms (manifest path and removal of service-worker registration).
- This is a frontend/source + Preview change only. It does not execute Migration 10 or change either Supabase database.


## Live Dev state reconciliation (2027-01-02)

The status notes above include historical snapshots and are not a reliable statement of the latest live Dev state. Reconcile them with the following newer evidence before any database action:

- User-provided live Dev diagnostics confirm migrations 17, 18 and 19 are executed and effective; the current `create_customer_booking` definition enforces registered Customer identity and listed service prices.
- User-provided project history reports 23A and 23B executed.
- Migration 25 (public service discovery) and Migration 26 (listed-price booking guard) are reported executed and verified in Dev. Migration 26 verification confirmed the price guard, registered-customer gate and slot policy remain enforced, with no table rows, grants, RLS or Storage changes.
- The latest live RPC audit confirms `list_public_parlours_v2`, `get_public_parlour_catalog`, `get_public_busy_slots`, and `create_customer_booking` exist with the expected grants and definitions.
- The latest live constraint audit confirms `appointments_no_overlapping_bookings` exists and applies to pending/confirmed appointments.

**Source reconciliation completed in GitHub on 2027-01-02:** exact source artifacts for `09_22_owner_manager_workspace.sql`, migrations 22, 23A/23B, the retired 23 stub, held migration 24, and migrations 25/26 have been restored to this branch from `parlour-saathi-service-discovery`. This restores source history only; it does not execute any SQL. The authoritative files are retained as historical source, including held/retired files; never batch-run this directory.

**Current holds remain:** Migration 08 is not executed; Migration 09 is prepared but not executed; Migration 24 is held; Migration 21 remains prepared/not executed unless a newer live verification explicitly supersedes that status. Do not run any held migration based only on this note.

See `docs/PARLOUR_SAATHI_MARKETPLACE_BACKEND_AUDIT_2027-01-02.md` for the complete marketplace/backend gap audit. No SQL was run and no database was changed while preparing this reconciliation.


## Corrected current Dev execution state (2027-01-02)

The following is the latest user-confirmed state and supersedes contradictory historical notes above:

- Migration 09 + 22 — executed in Dev on 2027-01-02 through the combined `09_22_owner_manager_workspace.sql` script.
- Migrations 17, 18 and 19 — executed and verified in Dev.
- Migration 21 — executed successfully in Dev.
- Migrations 23A and 23B — executed in Dev.
- Migration 25 — executed and verified in Dev. It creates `search_public_parlour_services(text, integer, integer)`; it is separate from the three public listing/catalog/availability RPCs already defined in `01_safe_read_rpc_foundation.sql`.
- Migration 26 — executed and verified in Dev. The latest live function definition confirms the NULL listed-price guard is present while registered-customer and slot-policy checks remain.
- Migration 24 — HOLD; do not execute. Manager/Staff workspace is excluded from current UI scope.
- Migration 08 — NOT executed; remains held pending the documented browser regression and negative authorization tests.
- Migration 10 — reported executed in Dev; continue to verify its live function and slot-parser policy before relying on migration-state metadata.
- Production remains untouched.

The branch now tracks the recovered SQL source files, but this does not prove a complete clean-room installation path. The current marketplace RPCs `list_public_parlours_v2`, `get_public_parlour_catalog`, and `get_public_busy_slots` are defined in Migration 01; `create_customer_booking` originates in Migration 04 and is patched by later migrations 10, 18 and 26. The current live Dev definitions remain the authority for deployed behavior.


## Migration 27 — dated parlour closures (DRAFT, NOT EXECUTED)

- `27_parlour_dated_closures_DRAFT_NOT_EXECUTED.sql` is a proposed additive design for one-off full-day and partial-day closures.
- `27_read_only_closure_preflight.sql` is a read-only diagnostic to run in Dev before reviewing/approving the draft.
- The draft creates a parlour-scoped closure table with RLS enabled and no browser table grants/policies; adds Owner/organization Owner/Admin RPCs to create, list and deactivate closures; exposes closure intervals through the existing public busy-slot RPC; and uses an appointment trigger as the final booking guard.
- Existing pending/confirmed appointments are not modified. Creating a closure that overlaps an existing pending/confirmed appointment is rejected. Appointment writes and closure creation serialize on the parent parlour row to reduce race conditions.
- The draft is **not approved for execution yet**. Review its SQL against the read-only preflight output and validate the exact role-helper semantics, project identity, default privileges, and trigger interactions first. Do not run it in Production or run any migration bundle.


## Migration 28 — customer favourites (DRAFT, NOT EXECUTED)

- `28_customer_favourites_DRAFT_NOT_EXECUTED.sql` is an additive Dev-only draft. It creates `customer_favourites(user_id, parlour_id, created_at)` with a composite primary key and cascading foreign keys to `auth.users` and `parlours`.
- RLS is enabled; browser roles receive no direct table privileges and there are no table policies. Authenticated-only SECURITY DEFINER RPCs add, remove and list the signed-in customer's favourites. Add/list only expose parlours that are published and belong to an active organization (or have no organization).
- Duplicate saves are idempotent; remove is scoped to `auth.uid()`; guest/anonymous use is denied. No existing rows or booking data are changed.
- This draft has not been executed. Before execution, review the SQL against the current Dev role/default-privilege setup and test the migration's postconditions. Do not run against Production.


### Customer favourites frontend integration (source only)

- Customer marketplace cards now include a heart control. Authenticated Customer mode uses the three Migration 28 RPC wrappers; guest/unauthenticated clicks route to Customer sign-in rather than writing locally.
- Customer Profile includes a Saved Parlours section with refresh, open-details and remove actions. Favourite IDs are loaded for the signed-in customer and used to render saved/unsaved heart state. EN/MR/HI copy added.
- This frontend expects Migration 28 to be executed in Dev first. Until then, RPC calls will return a missing-function error; do not treat the feature as live. No browser or live Supabase test has been run.
