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
- `21_optional_booking_cancellation_reason.sql` — executed successfully in `Parlour-Saathi-Dev` on 2027-01-02 (user-confirmed). Adds nullable `appointments.cancellation_reason` (max 500 chars), preserves registered-customer ownership and future-booking eligibility checks, and adds a branch-scoped owner/manager/receptionist cancellation RPC. The reason is optional; supported values are localized UI labels, with optional free text for “Other”.

- `22_owner_manager_workspace_data_separation.sql` — prepared, **NOT executed**. Must be applied only after Migration 09 has been executed in Dev. Restricts `get_owner_parlour_data(uuid)` to branch owners and organization owners/admins, and adds a separate `get_manager_parlour_data(uuid)` RPC with operational-only data and no customer notes/auth identifiers. Does not modify existing rows or memberships. Do not execute in Production.
- `09_22_owner_manager_workspace_bundle.sql` — one-paste bundle containing only Migration 09 followed by Migration 22, each in its own transaction with postcondition checks. Use this bundle once in `Parlour-Saathi-Dev` instead of running the two individual files separately. Do not run the bundle after manually running either migration unless intentionally reapplying both in that order.
- `23_owner_team_management.sql` — prepared, **NOT executed**. Adds Owner-only team roster/invitation/deactivate/reactivate/revoke RPCs and a pending-invite acceptance trigger on `auth.users`. Existing Owners cannot be assigned/demoted/deactivated through the ordinary team UI; ownership transfer requires a separate audited workflow. Invitees who do not yet have a Supabase account are automatically added when they sign up using the invited email. The current MVP creates an in-app pending invite and copyable sign-up message; it does not send email automatically. No existing membership rows are deleted.
- `09_22_23_owner_manager_team_bundle.sql` — recommended one-paste Dev-only bundle containing migrations 09, 22 and 23 in dependency order, each in its own transaction with verification. Use this instead of the older 09+22 bundle for the current full workspace/team change. Do not run after manually applying any of these migrations unless intentionally reapplying the full sequence.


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


## Owner / Manager workspace separation (2027-01-02)

- Development work is isolated on branch `parlour-saathi-role-workspaces`; Production and the existing populated Dev database are not modified by GitHub source commits.
- Owner workspace: full branch/business controls. Manager workspace: bookings and services operations only; customer-management navigation, Owner settings, publishing and Receptionist integration are not shown.
- Branch switching now uses a request generation guard so stale responses from a previous branch cannot overwrite the newly selected branch. Failed loads show a localized retry state rather than silently leaving a blank screen.
- The frontend routes Manager data reads to `get_manager_parlour_data(uuid)`. Until Migration 22 is executed after Migration 09 in Dev, the Manager workspace read will intentionally fail; do not deploy this frontend to Preview before the required Dev migration and runtime tests.
- Current UI work is a development implementation. Owner Team & Access UI now supports Manager invitations, roster visibility, access deactivation/reactivation and pending-invite revocation. Receptionist/Staff workspaces and role assignment UI remain pending. Inline JavaScript syntax was successfully parsed with the V8 engine on 2027-01-02; this is static syntax validation only, not browser/runtime or visual verification. Mobile runtime verification, role negative tests and database RPC verification remain pending.
