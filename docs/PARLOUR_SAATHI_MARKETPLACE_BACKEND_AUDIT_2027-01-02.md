# Parlour Saathi — Marketplace & Product Gap Audit
Date: 2027-01-02
Branch reviewed: `parlour-saathi-market-ready`
Supabase target reviewed from user-provided read-only SQL output: `Parlour-Saathi-Dev`
Status: audit only; no database or production changes made.

## 1. Confirmed Dev backend capabilities

The live Dev RPC definitions and grants supplied on 2027-01-02 confirm:

- `list_public_parlours_v2(text, integer, integer)`: anonymous and authenticated execution; returns only parlour ID, name and address/location fields; only published parlours whose organization is active (or no organization) are listed; search covers name, area, city and address; limit is clamped to 1–100 and offset to nonnegative.
- `get_public_parlour_catalog(uuid)`: anonymous and authenticated execution; returns public parlour profile fields, active services with listed prices/durations, and weekly business-hours/break data. It does not return customer records or appointment details.
- `get_public_busy_slots(uuid, date)`: anonymous and authenticated execution; returns start/end intervals only for pending/confirmed bookings of a published parlour in an active organization. No customer identity, phone, notes or appointment IDs are returned.
- `create_customer_booking(...)`: authenticated only; requires `auth.uid()` to have a `customer_accounts` row; booking name/phone come from that registered account, not caller-supplied identity parameters; validates published parlour, active organization, active services belonging to the selected parlour, non-null listed prices, service duration, future date/time, weekly opening hours/break, configured slot policy, and customer-record ownership/linking.
- `appointments_no_overlapping_bookings` is a live GiST exclusion constraint across parlour and appointment date/time range for pending/confirmed appointments. This is database-level overlap protection.
- Appointment status and time checks are present; customer booking inserts as `pending`.
- Public marketplace RPCs have fixed search paths and no direct PUBLIC execute grant. Public access is deliberately through the three field-limited discovery/availability RPCs; booking is not anonymous.

These findings are based on the user's live Dev query output, not on a fresh connection to Supabase by this tool.

## 2. Confirmed gaps / not yet demonstrated

- The inspected public schema inventory contains no holiday/special-closure/blocked-availability table. `business_hours` represents recurring weekday hours and breaks only.
- The booking RPC definition does not query a dated closure source. Therefore a one-off holiday or special closure is not currently enforced by the booking RPC.
- The current frontend onboarding code maps `weeklyHolidays` to seven `business_hours` rows. This is recurring weekly off, not calendar-date holiday management.
- In the inspected frontend file, no favourites/favorites implementation or dedicated special-closure workflow was found.
- The inspected frontend uses existing customer explore/search/bookings/profile views and owner dashboard/bookings/customers/services/settings flows. This is a functional base, not yet the approved final Direction C marketplace/owner experience.
- Direction C tokens (Warm Beige `#FBF7F2`, Deep Sage `#2F5D50`, Plus Jakarta Sans) were not found in the inspected `parlour_saathi_dev.html`; the visual foundation has not been applied to this branch's main Dev HTML.
- No explicit owner Busy 30m/1h/2h/custom workflow was found in the inspected source. Do not assume it exists.
- Reviews-related labels exist in localization strings, but the full public review-read and completed-booking review journey needs a separate source/RPC audit before marking it complete.

Absence from this source scan is not proof that a feature exists nowhere in every historical HTML copy. This audit is scoped to the active branch's `parlour_saathi_dev.html` and its tracked Dev migration directory.

## 3. Branch / migration source drift — important

The branch's `supabase/dev/README.md` contains stale statements saying migrations 18 and 19 are prepared but not executed. The user-provided latest Dev history says migrations 17, 18 and 19 were executed and verified; migrations 23A/23B and 25/26 were also reported executed, with migration 26 verified on 2027-01-02. The live `create_customer_booking` definition independently confirms the registered-customer gate and listed-price guard.

At the start of this audit the tracked `supabase/dev/` directory contained files only through migration 21. The exact historical source artifacts for `09_22_owner_manager_workspace.sql`, 22, 23A/23B, retired 23, held 24, and 25/26 have since been restored to this branch from `parlour-saathi-service-discovery` in separate GitHub commits. This was source-history recovery only; no SQL was executed. Migration 25 defines `search_public_parlour_services`, while the other three public discovery RPCs are sourced in Migration 01 and the booking RPC in Migration 04, then patched by later migrations.

Migration 08 remains intentionally unexecuted; do not apply blanket browser-table revokes until the documented owner/customer regression and negative authorization tests are complete. Migration 09 remains held. Production remains out of scope.

## 4. Recommended implementation sequence

1. **Source-of-truth reconciliation:** recover exact later migration files (including 23A/23B/25/26) from Git history/source branch and update the Dev README without replaying them.
2. **Holiday/closure design:** add a date-specific closure model only after a read-only schema/dependency preflight. Support full-day closure and optionally partial-day closure, parlour-scoped, with timezone interpretation fixed to Asia/Kolkata for the MVP. Preserve recurring `business_hours`.
3. **Trusted enforcement:** update public availability and `create_customer_booking` to reject a date/time overlapping an active closure. Owner writes must be authorized against the exact parlour membership. Add transaction-safe constraints/validation and tests; do not rely on frontend-only hiding.
4. **Owner UX:** add closure management in the Owner settings/availability area, with clear date, full/partial day, reason/label, create/edit/deactivate and confirmation before saving. No manager/staff workspace expansion.
5. **Customer UX:** show closed dates/times as unavailable; offer nearby alternatives only when real parlour, service, listed price and availability data support the suggestion.
6. **Direction C implementation:** the approved palette and initial visual foundation are now synced into the canonical `parlour_saathi_dev.html` on this branch. Remaining work is visual QA on Android, typography/localization checks, and completing missing Owner/Customer features. Avoid editing historical HTML copies or the separate PR #6/#7 branches.
7. **Release tests:** anonymous discovery; registered customer booking; unregistered denial; cross-parlour isolation; overlap race; weekly off; full-day and partial-day closure; closure edit/deactivation; existing confirmed booking preservation; Android narrow-screen, localization and PWA checks.

## 5. Safety / scope

- This audit and source-history recovery made no Supabase changes and did not touch Production.
- No migrations have been run. The restored SQL files and HTML sync are GitHub source changes only.
- Existing Dev Auth users, parlours, customers, appointments, reviews and confirmed bookings must remain intact.
- Future DB changes must be additive, preflighted, transaction-safe where possible and post-verified.
- Do not call the product market-ready until the release gates in `docs/market-ready-product-blueprint.md` pass.


## Follow-up source reconciliation

- Restored exact migration SQL artifacts to `parlour-saathi-market-ready`; see `supabase/dev/README.md` for the corrected current execution matrix.
- Synced `parlour_saathi_dev.html` in the market-ready branch to the reviewed Direction C source from `parlour-saathi-direction-c-ui` (commit `503d793048336b78eb63f46304f2e8356395405a`). The new file contains the approved Direction C tokens, service-first `search_public_parlour_services`, public parlour listing, catalog, busy-slot lookup and customer booking RPC calls. It also includes the Owner + Customer-only UI hiding override for legacy Manager workspace UI. This is a source-only GitHub change; no Preview deployment or database action occurred.
- Static recheck of the synced HTML confirms Direction C palette and existing marketplace RPC calls are present. At that point, Favourites, date-specific closure UI and an explicit Busy 30m/1h/2h/custom workflow were still absent; closure UI was subsequently added as documented below. Favourites and the explicit Busy workflow remain gaps. Customer review detail/read and completed-booking submit paths exist; marketplace-card review summaries were subsequently added as documented in section 7. All review flows still need live functional verification.


## 6. Dated closure UI progress — 2027-01-02

- Migration 27 was already executed and verified by the user in Dev; it was not rerun during this UI work.
- Added an Owner-only Closures sub-tab to `parlour_saathi_dev.html` with full-day and partial-time closure creation, optional reason, authorized list and deactivation RPC calls. Manager visibility is suppressed.
- Added English, Marathi and Hindi navigation labels. When the Owner view is restored after a refresh, `renderAll()` now re-renders the active Closures panel.
- Closure history now distinguishes inactive records and does not offer a second deactivation action for them.
- Customer booking already consumes `get_public_busy_slots`: returned intervals are converted to blocking appointments, refreshed when the date changes, and refreshed again immediately before booking submission. The Migration 27 RPC adds active closure intervals to this same public busy-slot response, so the existing slot checker blocks those intervals without a separate client-side closure model.
- Static validation: the main inline JavaScript block parses with `new Function`; source checks confirm create/list/deactivate RPC references, customer busy-slot mapping, pre-submit refresh, and Manager tab suppression.
- Not yet verified: rendered Android layout, live Owner RPC create/list/deactivate, Customer-visible closure blocking, customer/manager negative authorization, and production release. No deployment, SQL execution, or Production changes were made in this UI pass.


## 7. Customer Marketplace review and discovery pass — 2027-01-02

- Reviewed the Customer Explore/Search card renderer, service-first search RPC path, parlour detail modal, public review RPC, completed-appointment review submission path, customer booking list, and booking modal entry conditions.
- Added a bounded, lazy review-summary loader for up to 12 visible parlours per Explore/Search render. It uses the existing public approved-review RPC and caches the result in runtime state; no new database function or migration was introduced.
- Explore and Search cards now gain the actual approved average rating and review count when available. Parlours with no approved reviews do not receive a fabricated rating. A failed summary request is cached as empty for the current runtime to avoid an automatic retry loop; opening details retains its existing review-loading behavior.
- Existing customer review submission remains restricted in the UI to completed appointments and is backed by the existing server RPC; duplicate review handling remains in place.
- Existing service-first search uses the public search RPC with stale-response protection. Search results retain listed service prices/durations and location-based sorting/filtering when the customer shares GPS location.
- Static validation: main inline JavaScript parses successfully after the review-summary change. Latest app source commit: `ac1a7002b5bbeb476bd24759619b6a43207af573`.
- Not yet verified: actual Android rendering, review summary RPC responses against Dev, public review moderation visibility, end-to-end review submission, search result quality, booking slot UX under full/partial closures, and alternatives when a chosen parlour is full. No deployment, SQL execution, or Production changes were made.


## Incremental implementation after the 2027-01-02 audit — customer and owner UX

- Customer review summaries now load for all visible Explore/Search results, rather than only the first 12. Requests are processed with a maximum of four concurrent review lookups; failed lookups do not fabricate ratings and remain cached for the current runtime. Existing approved-review RPC and moderation model are unchanged.
- Customer booking filter, Owner dashboard, and Owner booking filters now use the India business date rather than the device's local date.
- Customer Profile refresh now checks the actual Promise.allSettled outcomes and existing refresh error state before showing a success toast; it no longer reports success unconditionally.
- If a booking is rejected because the slot was concurrently taken or blocked, the Customer booking flow now explains the conflict and offers a direct Search action prefilled with the selected service, so the customer can discover another parlour without restarting the journey.
- Owner dashboard now has a direct shortcut to the Closures screen (hidden from Manager workspace). Owner Closures includes quick busy-time blocks for 30 minutes, 1 hour, 2 hours, and a custom 5–720 minute duration. It creates a dated partial closure through the existing create_parlour_closure RPC with reason Busy; it does not create or modify a walk-in appointment. The complete requested duration must fit before 23:59 IST. Existing closure create/list/deactivate flow is preserved.
- Static validation after these changes: the single main inline JavaScript block parses successfully with new Function(...). String-level checks confirmed the review loader, concurrency cap, India-date filters, refresh outcome handling, quick busy presets/custom duration, closure RPC paths, fresh busy-slot recheck before booking, and review submission path.
- Still not verified: browser/Android rendering, live Dev RPC behavior for quick busy blocks, live closure overlap handling, and full end-to-end Customer/Owner workflows. No SQL was executed, no migration was added, and Production was not changed.
- Latest app source commit: 05574988c35b1ed54cb920bc7e30d1e1a3d37dfb.

- Customer online booking now offers only active services with a genuinely populated, valid listed price. Unpriced services may remain visible in the parlour catalogue as information, but are not selectable for online booking; if no priced services exist, the booking submit action is disabled with a clear localized explanation.

- Customer marketplace now has a guest-browse entry from the auth screen when the Dev Supabase client is configured. Guests can explore/search published parlours, see catalog prices and approved reviews, and switch language; bookings and booking history remain behind customer sign-in. The guest flow does not fabricate a session or bypass booking authorization.

- Release gate still open: the existing authenticated Customer flow is password-based. The new guest-browse path does not yet add phone OTP verification before booking; do not describe OTP as implemented until the Supabase SMS/OTP provider and verify flow are configured and tested.


- Customer completed-booking cards now include a **Book again** action. It reloads the same parlour's public catalogue, then preselects only previously booked services that still exist in the current active, priced catalogue. It does not reuse the old appointment date or time; the customer must choose a fresh date and available slot, and the normal booking RPC remains the final authority. This is a frontend convenience only; no favourite/rebook backend state or booking write was added.
- Rebooking code has been added to the Dev branch. It has not yet been exercised in a browser or against Dev Supabase. The full inline-script static parse is currently inconsistent during verification and must be resolved before calling the build release-ready.
- OTP remains an open release gate. The current auth adapter only implements password sign-in/sign-up and email confirmation resend; no signInWithOtp/verifyOtp flow exists. Phone OTP requires a configured SMS provider and a verified phone-auth flow. Existing password auth and registered-customer authorization have not been replaced.


- **Static syntax blocker resolved (2027-01-02):** the Manager-access registration message in `renderAuthScreen()` had an incomplete conditional expression (missing false branch). Replaced it with an explicit `if (managerUnavailable)` assignment. The complete non-empty inline application script now passes V8 compilation with `new Function`. This is a syntax check only, not browser rendering or live Supabase verification.
- **Rebooking preflight:** completed customer appointments are mapped with their original `service_id` values; the rebook action selects the same published parlour, fetches its current public catalogue, and preselects only matching currently bookable services. Current catalogue prices/durations are used. Old appointment date/time are not carried forward. The customer still chooses a new date and server-checked available slot. Browser and Dev RPC testing remain outstanding.


- **Rebooking UX refinement:** when a completed appointment contains service IDs that are no longer present in the current active/priced catalogue, the booking modal now explains (in EN/MR/HI) that those services are unavailable and asks the customer to choose from the current list. The app does not silently imply the old service remains bookable.
- **Post-fix static validation:** the full non-empty inline app script was recompiled after the syntax repair and after the rebooking note change; both checks passed. This remains static validation only. No browser, Android, or live Dev Supabase execution has been performed.


## Customer favourites — design progress (2027-01-02)

- User-provided Dev schema output confirms there is no existing favourites/favorites table among the targeted objects. `parlours` has RLS enabled and no policies were returned by the diagnostic; public discovery continues through the existing field-limited SECURITY DEFINER listing/catalogue RPCs.
- Added source-only draft `supabase/dev/28_customer_favourites_DRAFT_NOT_EXECUTED.sql` on `parlour-saathi-market-ready`. It defines a per-authenticated-user/per-parlour favourite relation, authenticated-only add/remove/list RPCs, published/active-organization checks, and no direct browser table grants. It is explicitly NOT EXECUTED.
- No Dev SQL, customer records, parlour records, appointments, reviews, Auth users, or Production resources were changed by this source commit. Frontend integration and live database execution/verification remain pending.


## Customer favourites frontend integration (2027-01-02)

- Added authenticated-only Supabase RPC wrappers for list/add/remove favourites; no direct table access.
- Marketplace cards include a 44px-minimum heart control; guest clicks request Customer sign-in. Customer Profile has a Saved Parlours panel with refresh, open-details, and remove actions. Favourite state is loaded for authenticated customers and localized in EN/MR/HI.
- Source commit: `dd62ca84e4dc2742e7269ce5013645f76430a274` plus lazy-load follow-up `39a4c7ef4cf0de6e6ac9d0117d256a685ec3d9c4`.
- Static source inspection confirms one inline script and presence of the UI/RPC/localization/auth-gate paths. No browser parse, browser render, Android test, or live Supabase RPC test has been performed. Workflow-run lookup for the latest commit returned no runs.
- Migration 28 remains a draft and has not been executed. Feature is not live until Dev migration execution and subsequent positive/negative authorization tests pass.

- Migration 28 draft was tightened before any execution: each SECURITY DEFINER RPC now requires both a valid authenticated session and an existing `customer_accounts` row for `auth.uid()`. This preserves the registered-Customer gate even if a non-Customer authenticated user calls the RPC directly.
