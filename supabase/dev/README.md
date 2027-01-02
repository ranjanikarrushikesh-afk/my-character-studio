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
- `09_restrict_receptionist_dashboard_data.sql` — executed in Parlour-Saathi-Dev on 2027-01-02 as part of `09_22_owner_manager_workspace.sql` (user-confirmed verification). It removes receptionist access to the full owner dashboard payload until a restricted receptionist view exists.
- `10_customer_booking_slot_policy.sql` — executed in Dev. It enforces configured manual slots, disabled auto-generation, and the configured generated-slot interval inside the trusted customer booking RPC; frontend-only filtering is not relied on.

- Migration 09 preflight also verifies the branch-role and organization-role authorization helper functions exist.
- Migration 10 preflight verifies the organizations table and both authorization helpers; its post-create verification now aborts the transaction unless the booking RPC is SECURITY DEFINER with the approved fixed search_path, authenticated-only execute permissions, and the private slot parser has no browser/PUBLIC execute permission.

- `08_revoke_browser_table_access.sql` — **NOT executed**. It remains blocked until Migrations 09, 10, 18 and 19, Owner and Customer browser regression, and negative cross-branch authorization tests pass. Its preflight and revoke/verification lists include `customer_accounts`; it checks registered Customer gates for booking, history, cancellation and review submission before revoking direct browser-role table access.


- `11_read_only_onboarding_rpc_definition.sql` — read-only, one-cell diagnostic to recover the exact existing `create_parlour_onboarding_v1(...)` definition and its security metadata. Run only in Dev; it performs no writes. This is needed because the function's original CREATE FUNCTION source is not yet tracked.
- `12_onboarding_foundation.sql` — recovered source for `create_parlour_onboarding_v1(...)`, `add_parlour_creator()`, and the `after_parlour_created` trigger. Source was recovered read-only from Dev on 2026-12-31. It includes authenticated-only onboarding RPC ACL, a non-browser-executable trigger function, fixed search paths, preflight and postcondition checks. This is a source-recovery artifact for controlled fresh-project reconstruction; **do not execute it against the existing populated Dev database or Production**. The surrounding base-schema DDL and all fresh-project prerequisites still require a separate completeness audit.

## Important migration notes

- `17_customer_account_registry.sql` — executed and verified in Dev on 2027-01-02. Customer1 is registered; Customer2 remains unregistered. RLS is enabled, direct authenticated/anon SELECT is unavailable, and registry RPCs are SECURITY DEFINER with fixed search_path and authenticated-only execution.
- `18_registered_customer_booking_enforcement.sql` — executed and verified in Dev on 2027-01-02. Registered Customer gate and existing slot policy are enforced; booking RPC has fixed search_path and authenticated-only execution. Private slot helper has no anon/authenticated execute. Existing appointment rows, table grants, policies and Storage were unchanged.

- `26_customer_booking_requires_listed_prices.sql` — prepared on 2027-01-02, **NOT EXECUTED**. It narrowly patches the verified Migration 18 customer booking RPC to reject any selected active service whose database price is NULL, preserving the registered-customer gate, slot policy, function owner/search_path and authenticated-only execute ACL. No table, row, grant, RLS or Storage changes are intended. Execute only in Dev after reviewing the complete script and receiving explicit approval.
- `19_registered_customer_history_review_enforcement.sql` — executed and verified in Dev on 2027-01-02. Registered Customer gate, history ownership, cancellation rules, review ownership and moderation are preserved. Existing rows, table grants, table policies and Storage were unchanged.
- `21_optional_booking_cancellation_reason.sql` — executed successfully in `Parlour-Saathi-Dev` on 2027-01-02 (user-confirmed). Adds nullable `appointments.cancellation_reason` (max 500 chars), preserves registered-customer ownership and future-booking eligibility checks, and adds a branch-scoped owner/manager/receptionist cancellation RPC. The reason is optional; supported values are localized UI labels, with optional free text for “Other”.

- `22_owner_manager_workspace_data_separation.sql` — executed in Parlour-Saathi-Dev on 2027-01-02 as part of `09_22_owner_manager_workspace.sql` (user-confirmed SQL Editor success). It restricts `get_owner_parlour_data(uuid)` to branch owners and organization owners/admins and adds a separate operational `get_manager_parlour_data(uuid)` RPC. Do not execute in Production.
- `23A_team_invite_table_trigger.sql` and `23B_team_management_rpcs.sql` — executed in Parlour-Saathi-Dev on 2027-01-02 (user-confirmed SQL Editor success). They add the Owner-only roster/invitation/deactivate/reactivate/revoke RPCs and pending-invite acceptance trigger. Existing Owners cannot be assigned/demoted/deactivated through ordinary team management. Invitees without an account are attached when they sign up using the exact invited email. The MVP creates a pending invite and copyable sign-up message; it does not send email automatically.
- `24_manager_private_notes_redaction.sql` — legacy Manager-only privacy patch. **HOLD — DO NOT EXECUTE** as part of the current Owner + Customer product path. Manager/Staff workspace is excluded from the final product scope. Preserve existing legacy memberships and database records; do not expand Manager functionality.
- `09_22_owner_manager_workspace_bundle.sql` — legacy one-paste bundle for a fresh ordered application of 09+22. Do not run against the current Dev database because those migrations have already been applied.
- `23_owner_team_management.sql` and `09_22_23_owner_manager_team_bundle.sql` — legacy/retired combined scripts. Do not run. The current Dev application used the split 23A then 23B files; the oversized combined bundle is an instruction-only stub.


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
- The frontend routes Manager data reads to `get_manager_parlour_data(uuid)`. Migration 09+22 and split migrations 23A+23B have been applied in Dev, based on the user's successful SQL Editor outputs.
- Dev Preview deployment workflow #62 succeeded on 2027-01-02. The user completed the Owner and Manager workspace smoke-check steps on Android; this is user-reported testing, not an independent browser automation run. Full invite-acceptance, negative RPC authorization and branch-switch race tests remain rollout gates.
- Code review identified that the Manager RPC removed `customer_user_id` but still returned `appointments.notes`. This is a privacy issue. Corrective script `24_manager_private_notes_redaction.sql` is prepared but **NOT YET EXECUTED**; do not merge until it is applied and its verification passes in Dev.
- Owner Team & Access UI supports Manager invitations, roster visibility, access deactivation/reactivation and pending-invite revocation. Receptionist/Staff workspaces remain a separate pending implementation stage. Production remains untouched.
- Follow-up auth correction (2027-01-02): Owner capability is now derived only from Owner/Organization Owner/Admin memberships; Manager capability is separate. Manager-only accounts receive a Manager sign-in path and do not receive an Owner switch. The cross-workspace branch switcher is hidden while in Manager workspace. A user with genuinely separate Owner and Manager memberships may still choose their Owner workspace at sign-in; that does not grant Owner permissions on the Manager branch. Source change is committed on the same isolated branch; Preview validation and runtime checks are pending.


## Public service-first discovery (2027-01-02)

- `25_public_service_discovery.sql` — executed and verified in Dev on 2027-01-02. `search_public_parlour_services(text,integer,integer)` exists as a SECURITY DEFINER RPC; anon and authenticated execute are enabled, PUBLIC execute is disabled. No table rows, table grants, RLS or Storage changed.
- Adds `search_public_parlour_services(text, integer, integer)`, a stable, fixed-search-path SECURITY DEFINER read RPC.
- Returns only published/active parlour public profile fields and active service name/description/price/duration. It does not return appointments, customers, memberships, notes, WhatsApp settings or identifiers.
- Grants execution to anon/authenticated only; removes PUBLIC execute and changes no table grants, RLS policies, Storage objects or existing rows.
- Migration 25 was executed and verified in `Parlour-Saathi-Dev` on 2027-01-02. Do not run it again as a new deployment step and never run it in Production. The verified RPC is available to anon/authenticated callers only; PUBLIC execute is disabled. No table rows, table grants, RLS policies or Storage objects changed.
- Customer search labels and the service-first hint are localized in English, Marathi and Hindi. A missing service price is displayed as “Price not listed” (localized), not incorrectly shown as ₹0.
- If the new RPC has not yet reached the database schema cache, Customer Search shows a localized temporary-unavailable message instead of exposing a raw PostgREST error. Other RPC failures remain visible for diagnosis.
- Migration 25 preflight checks the organization lifecycle columns and the numeric/integer service types and numeric/double-precision coordinate types used by its RPC return contract; post-create verification checks the postgres owner, set-returning shape, stable SECURITY DEFINER configuration, fixed search_path, public lifecycle filters and explicit execute ACLs.


## Final product scope and latest verified state (2027-01-02)

- Final product scope: **Owner App + Customer Marketplace + official WhatsApp automation**. No Manager/Staff workspace in the product roadmap. Existing legacy Manager memberships, tables, RPCs and records are preserved; do not recreate, invite, test or expand Manager functionality.
- Migrations 17, 18, 19 and 25 have been executed and verified in `Parlour-Saathi-Dev` from the user's final SQL verification outputs. Production remains untouched.
- Migration 24 is on hold and is not part of the current product path.
- PR #6 (`parlour-saathi-service-discovery`) remains Draft and unmerged. Customer Search now calls `search_public_parlour_services`; runtime, negative privacy and full booking regression tests plus Preview deployment are still pending. Do not merge or deploy yet.
- Next work: validate service-first discovery against Dev data, audit customer card -> parlour detail -> date/time -> server-validated booking, and test Owner booking/calendar flows. Preserve existing Auth users, organizations, parlours, bookings and test data; never reset or recreate data.


## Final product scope and latest verified state (2027-01-02)

- Final product scope: **Owner App + Customer Marketplace + official WhatsApp automation**. No Manager/Staff workspace in the product roadmap. Existing legacy Manager memberships, tables, RPCs and records are preserved; do not recreate, invite, test or expand Manager functionality.
- Migrations 17, 18, 19 and 25 have been executed and verified in `Parlour-Saathi-Dev` from the user's final SQL verification outputs. Production remains untouched.
- Migration 24 is on hold and is not part of the current product path.
- PR #6 (`parlour-saathi-service-discovery`) remains Draft and unmerged. Customer Search calls `search_public_parlour_services`; unlisted prices display as “Price not listed”, and the UI blocks online booking when any selected service lacks a listed price. Migration 26 is prepared but NOT EXECUTED to close the backend NULL-price bypass. The Customer RPC wrapper now rejects unlisted prices before network submission, and the busy-slot loader discards stale responses that return after a parlour switch. The final EN/MR/HI Customer Search dictionary entries now consistently describe service search; duplicate keys that overrode the new copy were removed. Static source comparison confirms all three Migration 26 replacement anchors match the current Migration 18 source exactly once; the SQL has not been executed or runtime-tested. Runtime, negative privacy and full booking regression tests plus Preview deployment are still pending. Do not merge or deploy yet.
- Migration 26 latest source commit: `237602827b98f41b3628231c22c9fb9748af0f1e` (preflight includes registry and slot-parser checks).
- Latest Customer UI source commit: `a49ac2259b5ee1c4f44a0aeeec70610c46f4bd02`.
- Next work: validate service-first discovery against Dev data, audit customer card -> parlour detail -> date/time -> server-validated booking, and test Owner booking/calendar flows. Preserve existing Auth users, organizations, parlours, bookings and test data; never reset or recreate data.
