# Parlour Saathi — Current-State & Gap Audit

**Audit date:** 2 January 2027  
**Audited source:** `parlour_saathi_dev.html` on `parlour-saathi-role-workspaces` (source blob `bdc547e8d2a9a883b9866c1e2d2d78cedff372cd`).  
**Preview:** `parlour-saathi-dev-preview` commit `0228aff0cacedc2f5afe06166faf80a46f26ed20`; GitHub Actions deployment workflow #64 completed successfully. Preview `index.html` matches the source after the two documented Preview-only transforms (remove the manifest link; replace service-worker registration with the Preview-disabled comment). This is source/deployment verification, not a full end-to-end browser test.

## 1. What exists in the current app

### Owner experience
- Owner dashboard, bookings, customer records, service catalogue/prices and parlour settings.
- Owner-side booking operations and existing Supabase RPC integration.
- The Parlour section currently exposes Services, Receptionist/WhatsApp, Settings and Team & Access tabs.
- Team & Access and Manager workspace code are present in the current source branch. The user has decided not to offer Manager/Staff access in the current product scope.

### Customer experience
- Customer Explore loads published parlours from the backend.
- Location permission and radius filtering are present.
- Customer Search currently searches published parlours by text (name/location fields handled by the public-list RPC); it is not yet a service/time/budget matching engine.
- Selecting a parlour loads that parlour's public catalogue, services, prices, duration and business hours.
- Customer then books with the selected parlour. Public busy slots are loaded for the selected parlour/date.
- Parlour details include address/location, call/directions actions, services/prices and public reviews.

### Reviews
- UI permits review submission only for an authenticated customer and a completed appointment.
- Client blocks a second review in the current session.
- Submission goes through `submit_customer_review`; source comments and RPC contract indicate the server validates appointment ownership/completion and queues moderation.
- Public reviews load through `get_public_parlour_reviews`, which is documented in source as returning approved reviews only and omitting customer/appointment identifiers.
- This is a useful foundation; moderation workflow, review dispute/appeal and anti-fraud monitoring still need end-to-end verification.

### WhatsApp
- Current implementation is **not a connected WhatsApp automation service**.
- `WhatsAppService.cloudApiConnected` is hard-coded false.
- `sendViaCloudAPI()` is a placeholder that returns `sent:false`.
- Current outbound flow is manual click-to-WhatsApp (`wa.me`) using editable templates.
- The Receptionist screen is explicitly a preview/configuration interface; its toggle only changes local demo state.
- Phone Number ID and Business Account ID fields are metadata placeholders, not a live Meta Cloud API integration.
- There is no verified webhook, inbound message processor, delivery-status handling, official template lifecycle, consent ledger or automated booking transaction in this implementation.

### Marketplace
- The app already has the beginnings of a hyperlocal directory: published parlour list, location/radius, text search, parlour detail, services/prices and directions.
- It is not yet a full service-led marketplace.
- Missing flagship journey: customer chooses a service + date/time window + budget/distance, sees all suitable parlours with real available slots, and can book one without manually opening each parlour.
- Missing cross-parlour fallback: when the chosen parlour has no slot, suggest other suitable nearby parlours with verified availability.
- Missing network-wide cancellation/empty-slot waitlist and recovery.
- Search/list ranking and availability freshness need explicit rules and telemetry.

## 2. Important project and database state

- Dev database is `Parlour-Saathi-Dev`; Production is `Parlour-Saathi`.
- Preserve existing Dev and Production users, organizations, parlours, memberships, appointments, services and reviews. No reset/recreation.
- User-confirmed executed in Dev: migrations 01–07, Migration 09+22 through `09_22_owner_manager_workspace.sql`, split migrations 23A and 23B, Migration 10, and Migration 21 (see `supabase/dev/README.md` for the complete execution ledger and caveats).
- Manager and Team database structures/memberships already exist in Dev. The product decision is to defer these experiences, not delete their data or rewrite history.
- `24_manager_private_notes_redaction.sql` remains **not executed**. It removes both `customer_user_id` and private `notes` from the Manager RPC payload and verifies security settings. Since the Manager RPC is still present in Dev, this is a known outstanding privacy patch. Before the current UI scope is released, choose and verify a database-level plan: apply the redaction and/or explicitly disable Manager RPC execution for authenticated browser users. Do not assume hiding the Manager UI alone secures the RPC.
- Migration 08 remains blocked pending its documented prerequisites; do not run it as a shortcut.
- Production remains untouched.

## 3. Role/access decision

Current product scope:
- Active experiences: Owner and Customer.
- Deferred: Manager, Staff, Receptionist team roles, Team & Access invitations/roster and multi-role workspace chooser.
- Preserve existing rows, membership records, RPC definitions and migrations unless a separately reviewed reversible database change is approved.
- Frontend hiding is not database security. The app must not expose Manager mode, but database permissions must also be reviewed so an old Manager membership cannot invoke operational RPCs directly.
- An existing account with both Owner and Manager memberships should still receive only its legitimate Owner access in the current release; Manager membership must not grant Owner rights on another parlour.

## 4. Prioritised gap list

### P0 — Safe, simple current product
1. Keep Owner and Customer as the only normal login/workspace paths.
2. Remove Team & Access and Manager/Staff choices from the normal UI; replace Manager-only sign-in with a clear “this access type is not currently available” message, without offering an accidental Owner-onboarding bypass.
3. Keep the Owner dashboard and existing booking/services/customer workflows stable.
4. Resolve the outstanding Manager RPC privacy/access finding in Dev before any related code is merged.
5. Confirm customer account, review and booking RPC security gates; run negative cross-parlour tests.

### P1 — Marketplace usefulness
1. Service-first search, not only parlour-name/location search.
2. Date/time-window and budget filters.
3. Fresh, server-authoritative available slots across multiple parlours.
4. Smart Nearby Match when the preferred parlour is full.
5. Atomic booking/slot reservation so two customers cannot take the same slot.
6. Verified business profile and review signals.

### P2 — Marketplace signature loop
1. Customer opt-in to a service/time/area waitlist.
2. Saathi Slot Rescue for cancellations and owner-released gaps.
3. Favourite and one-tap rebooking.
4. Measure new-customer acquisition and recovered appointments for the owner.

### P3 — Real WhatsApp automation
1. Confirm Meta policy and provider eligibility immediately before implementation.
2. Use the official WhatsApp Business Platform or an approved provider; each parlour controls/owns its business number and grants required access.
3. Build inbound webhook, message routing, approved templates, consent/opt-out ledger, delivery receipts and human escalation.
4. Connect the bot to the same authoritative services, availability and booking RPCs as the marketplace.
5. Make the bot business-specific and task-oriented; it must never invent price or availability or confirm an uncommitted slot.
6. Display message/provider costs to the owner.

## 5. Release gates

- No Production deployment until Dev verification, security tests and customer/owner regression pass.
- No SQL is to be run in Production.
- No user testing should be requested for a Preview build until the exact source commit, successful Pages workflow and matching Preview artifact are verified.
- Do not ask the user to repeat tests already completed on the earlier build.
- Do not describe WhatsApp as automated until a real inbound/outbound Cloud API round trip and booking integration have been tested.
- Do not describe the marketplace as live service/time matching until it returns cross-parlour real-time availability and can safely book the chosen slot.

## 6. Evidence inspected

- Source: `parlour_saathi_dev.html` — customer Explore/Search, public parlour catalogue, public busy-slot reads, reviews RPC calls, WhatsApp placeholder and Manager/Team UI.
- `supabase/dev/README.md` — user-reported Dev migration execution and pending security patch.
- Preview repository workflow #64 — inline JavaScript validation and GitHub Pages deployment succeeded.
