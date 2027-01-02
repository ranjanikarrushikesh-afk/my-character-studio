# Parlour Saathi — Market-Ready Product Blueprint

Status: product baseline and implementation plan. This document is not a claim that the product is launch-ready.

## Product goal

Build one India-ready, mobile-first beauty-parlour platform with two equally important experiences:
1. Customer Marketplace: discover, compare, and book nearby parlours.
2. Owner Business App: manage parlour operations, availability, customers, bookings, and growth.

Manager and Staff workspaces are out of the current product scope. Preserve legacy database records and RPCs unless a separately reviewed migration proves a safe need to change them.

## Final visual direction

- Warm Beige canvas: #FBF7F2
- White surfaces: #FFFFFF
- Deep Sage primary: #2F5D50
- Soft Sage: #7FA293 (not for small text unless contrast-tested)
- Terracotta accent: #C86B4B
- Espresso Charcoal: #231F1E
- Muted Taupe: #6E6560
- Border: #E5DDD4
- Owner canvas: #F4F1EC
- Fonts: Plus Jakarta Sans or Inter with Noto Sans Devanagari fallback.
- Minimum touch target: 48px; 8px spacing grid; 16–18px card radius; restrained shadows and motion.
- Customer navigation: Home, Search, Bookings, Profile.
- Owner navigation: Home, Bookings, Services, Clients, More.
- English, Marathi, Hindi localization; preserve brand name Parlour Saathi.

## Customer Marketplace requirements

- Browsing, parlour profiles, services, prices, duration, reviews, and opening information without mandatory login.
- Service-first search and location-based discovery.
- Transparent prices and service duration; no fake availability or ratings.
- Real-time slot availability with server-side double-booking prevention.
- OTP-verified customer login before booking.
- Booking confirmation, upcoming/past bookings, cancellation rules, history, favourites, and rebooking.
- Suggest nearby parlours with real matching services, prices, and availability when the selected parlour is full.
- Reviews only after OTP-verified completed bookings; one review per booking.
- Pay-at-parlour for MVP; no mandatory advance payment.

## Owner Business App requirements

- Owner-only account experience, with clear account-mode separation from Customer.
- Business profile, photos, location, contact, opening hours, weekly off, holidays, special closures.
- Services with owner-reviewed price, duration, visibility and publish state; seeded templates must never publish unreviewed prices.
- Booking queue, next appointment, today's summary, customer details and history.
- One-tap Busy for 30m/1h/2h/custom, separate from walk-in appointments and never cancelling confirmed bookings.
- Walk-ins, availability management, customer records, booking notifications, offers, verified reviews, basic revenue and repeat-customer insights.
- Avoid unnecessary charts, inventory, GST and staff/manager workspaces in the initial product.

## Shared platform foundations

- Supabase Auth, RLS, least-privilege RPCs and storage policies.
- Server-authoritative booking and slot validation; no client-only security.
- Idempotent booking writes, transaction-safe overlap prevention and lifecycle consistency.
- Privacy-safe customer data access; owners see only data belonging to their parlour and legitimate bookings.
- Auditability for privileged changes; safe error messages and rate limits for OTP and public discovery.
- PWA installability and responsive Android-first UI; test small screens, slow networks and accessibility.
- Backups, monitoring, error logging, privacy policy, terms, support and incident response before public launch.

## WhatsApp roadmap

Phase 1: click-to-WhatsApp with prefilled enquiry/booking details.
Phase 2: official WhatsApp Business Platform integration, client-owned number, opt-in templates, owner notifications and reminders.
Do not promise automated WhatsApp messaging until provider onboarding, consent, templates and webhook security are complete.

## Existing-Dev continuation policy (approved 2027-01-02)

- Continue development in the existing `Parlour-Saathi-Dev` Supabase project because the account has reached its Free Plan active-project limit and the user does not want to pause, delete, or upgrade any project.
- Production (`Parlour-Saathi`) remains strictly untouched.
- Do not reset, recreate, truncate, or bulk-replace Dev data. Preserve all existing Auth users, organizations, parlours, services, customer records, appointments, reviews and confirmed bookings.
- Keep using the four agreed test identities where they already exist; do not recreate accounts or invent passwords:
  - Owner 1: rranjikar45+parloursaathi-test@gmail.com → Test Parlour 1 (verify account exists before any mapping)
  - Owner 2: rushir1911+parloursaathi-test2@gmail.com → Test Parlour 2
  - Customer 1: rbr.rs.rushikesh+parloursaathi-test@gmail.com → Test Customer 1
  - Customer 2: ranjanikarrushikesh+parloursaathi-test2@gmail.com → Test Customer 2
- Any new schema, table, function, policy or data change must be additive, explicitly scoped, preflighted read-only, reviewed for dependencies, transaction-safe where possible, and post-verified.
- Do not run historical SQL files as a batch. The Dev migration README is authoritative for which files were executed, held, or prepared only.
- If a feature cannot be safely isolated from existing Dev records, stop and design a safe migration rather than modifying or deleting user data.

## Known migration and data cautions from the previous Dev environment

- Migration 26 (customer booking requires listed prices) was executed and verified in Dev: listed-price guard enforced; registered-customer gate and slot policy preserved; no table rows/grants changed.
- Migrations 23A and 23B were previously reported executed.
- Migration 24 (manager private-notes redaction) was held and not executed.
- Migration 08 was not executed.
- Migration 10 parser/application status was historically uncertain and requires a fresh preflight.
- Existing confirmed bookings, customer history, and legacy records in old Dev must remain untouched.
- These facts describe the old Dev environment only; they do not imply that the new environment has these migrations applied.

## Release gates — do not call market-ready until all pass

1. Dev schema and migration-state audit; verify all required functions, grants, RLS policies and constraints without changing existing records.
2. Auth: four test accounts, strict Owner/Customer mode separation, session persistence, password reset and OTP flows.
3. RLS/security review: cross-parlour access tests, anonymous access tests, RPC execute grants, storage access.
4. Customer journey: discover → compare → select service → see real slots → OTP → book → confirmation → history → cancel/review policy.
5. Owner journey: sign in → configure parlour → publish reviewed services → set hours/closures → receive/manage booking → walk-in/Busy → customer history.
6. Concurrency test: two customers attempt the same slot; only one booking succeeds.
7. Availability edge cases: weekly off, holiday, special closure, Busy block, walk-in, service duration, buffers and timezone.
8. Android testing on narrow screens, install/PWA, keyboard, screen reader labels, network interruption and refresh.
9. Localization review for English, Marathi and Hindi, including long Devanagari labels and validation messages.
10. Privacy, terms, support, backup/restore, monitoring and production deployment checklist.

## Working rules

- Build in small reviewable commits on this branch.
- Keep Production and the existing Dev untouched.
- Do not merge or deploy while security, runtime, Android and end-to-end checks are incomplete.
- Any database mutation must have a read-only preflight, explicit scope, transaction/rollback plan and post-change verification.
