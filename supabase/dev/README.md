# Parlour Saathi — Dev database change log

**Scope:** `Parlour-Saathi-Dev` only. Never run these files against Production (`Parlour-Saathi`).

## Verified execution state (2026-12-31)

- `01_safe_read_rpc_foundation.sql` — executed.
- `02_review_security_rpc.sql` — executed.
- `03_customer_history_cancel_rpc.sql` — executed.
- `04_customer_booking_rpc.sql` — executed.
- `05_owner_booking_rpc.sql` — executed.
- Migration 06 — executed as the three authoritative files `06a`, `06b`, and `06c`.
- `07_parlour_logo_storage.sql` — executed.
- `09_restrict_receptionist_dashboard_data.sql` — prepared, **NOT executed**. It removes receptionist access to the full owner dashboard payload until a restricted receptionist view exists.
- `10_customer_booking_slot_policy.sql` — executed in Dev. It enforces configured manual slots, disabled auto-generation, and the configured generated-slot interval inside the trusted customer booking RPC; frontend-only filtering is not relied on.

- Migration 09 preflight also verifies the branch-role and organization-role authorization helper functions exist.
- Migration 10 preflight verifies the organizations table and both authorization helpers; its post-create verification now aborts the transaction unless the booking RPC is SECURITY DEFINER with the approved fixed search_path, authenticated-only execute permissions, and the private slot parser has no browser/PUBLIC execute permission.

- `08_revoke_browser_table_access.sql` — **NOT executed**. It remains blocked until Migrations 09, 10, 18 and 19, Owner and Customer browser regression, and negative cross-branch authorization tests pass. Its preflight and revoke/verification lists include `customer_accounts`; it checks registered Customer gates for booking, history, cancellation and review submission before revoking direct browser-role table access.


- `11_read_only_onboarding_rpc_definition.sql` — read-only, one-cell diagnostic to recover the exact existing `create_parlour_onboarding_v1(...)` definition and its security metadata. Run only in Dev; it performs no writes. This is needed because the function's original CREATE FUNCTION source is not yet tracked.
- `12_onboarding_foundation.sql` — recovered source for `create_parlour_onboarding_v1(...)`, `add_parlour_creator()`, and the `after_parlour_created` trigger. Source was recovered read-only from Dev on 2026-12-31. It includes authenticated-only onboarding RPC ACL, a non-browser-executable trigger function, fixed search paths, preflight and postcondition checks. This is a source-recovery artifact for controlled fresh-project reconstruction; **do not execute it against the existing populated Dev database or Production**. The surrounding base-schema DDL and all fresh-project prerequisites still require a separate completeness audit.

## Important migration notes

- `18_registered_customer_booking_enforcement.sql` — prepared, **NOT executed**. Replaces the customer booking RPC so it requires a row in `customer_accounts` for `auth.uid()` and derives the booking name/phone from that registered account (not caller-supplied RPC arguments). It preserves the existing RPC signature and authenticated-only grant model; it does not change table rows, RLS policies, table grants, Storage, or existing bookings. Apply only to `Parlour-Saathi-Dev`, after confirming Migration 17 is present. Customer1 is registered; Customer2 remains unregistered and should be denied at the database boundary.

- `19_registered_customer_history_review_enforcement.sql` — prepared, **NOT executed**. Depends on Migration 17 and protects Customer booking history, cancellation and review submission by requiring a registered `customer_accounts` row for `auth.uid()`. It preserves appointment ownership, cancellation eligibility, completed-appointment review eligibility and pending moderation. No existing rows, table grants, RLS policies or Storage objects are changed.
- `21_optional_booking_cancellation_reason.sql` — prepared, **NOT executed**. Depends on Migration 17 being applied first (already executed in Dev). It is compatible with later Migrations 18 and 19; those later migrations must not overwrite the two-argument cancellation RPC. Adds nullable `appointments.cancellation_reason` (max 500 chars), preserves registered-customer ownership and future-booking eligibility checks, and adds a branch-scoped owner/manager/receptionist cancellation RPC. The reason is optional; supported values are localized UI labels, with optional free text for “Other”. Do not deploy the updated cancellation UI to Preview until this migration has been executed and verified in Dev.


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

**Source drift:** this branch currently tracks migration SQL only through 21; exact source artifacts for 23A/23B/25/26 are absent from this directory. Recover the authoritative original files from their source branch/history and commit them here before treating this branch as a reproducible database migration record. Do not recreate or replay them from memory or inferred SQL.

**Current holds remain:** Migration 08 is not executed; Migration 09 is prepared but not executed; Migration 24 is held; Migration 21 remains prepared/not executed unless a newer live verification explicitly supersedes that status. Do not run any held migration based only on this note.

See `docs/PARLOUR_SAATHI_MARKETPLACE_BACKEND_AUDIT_2027-01-02.md` for the complete marketplace/backend gap audit. No SQL was run and no database was changed while preparing this reconciliation.
