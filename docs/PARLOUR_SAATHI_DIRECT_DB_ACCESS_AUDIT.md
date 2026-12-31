# Parlour Saathi — Dev Direct Database Access Audit

Date: 2026-12-31
Scope: `parlour_saathi_dev.html` on `parlour-saathi-dev-rpc-integration`.
Environment: Dev only. This document is an audit plan; it does not authorize Production changes.

## Verified current failure

The current Owner Sync begins by calling `pushOwnerSettings()`. That function performs a direct `SELECT` on `public.parlours` and throws `parlours: record not found, nothing was saved.` when no row is returned. The Dev project has RLS enabled on all 12 public tables and currently has zero RLS policies. The Owner context RPC succeeds, which explains why login and branch resolution work while direct table access fails.

## Direct table access inventory

A source scan found 27 direct PostgREST call sites (some are multiple calls within one method):

| Area | Direct access | Required replacement |
|---|---|---|
| Profile | Read and upsert own `profiles` row | Keep self-only access behind narrowly scoped RPC or explicit self-only RLS policy |
| Onboarding extras | Direct `parlours` update/read | Owner-authorized RPC; preserve onboarding idempotency |
| Publish readiness | Read `parlours`, `services`, `business_hours` | Branch-authorized read RPC |
| Publish action | Direct `parlours.status` update | Server-authorized publish RPC |
| Owner dashboard pull | Read `parlours`, `business_hours`, `services`, `customers`, `appointments`, `appointment_services` | Branch-authorized combined read RPC(s), with least-data response |
| Logo | Read/update `parlours.logo_url` | Owner-authorized logo metadata RPC; Storage upload policy handled separately |
| Owner settings | Read/update `parlours`, upsert `business_hours` | Atomic owner-settings RPC; update profile only for the authenticated user |
| Services | Upsert/update/delete `services`; check `appointment_services` usage | Service save/deactivate/delete RPCs; preserve historical appointment snapshots |
| Customers | Read/update/insert `customers` by branch and phone | Branch-authorized customer upsert RPC; never claim/link customer auth identity without verification |

## Required implementation order

1. Add a narrowly scoped Owner Settings read/write RPC. It must authorize the active organization owner/admin or authorized branch owner on the server, validate only supported columns, update business hours atomically, and never overwrite non-dirty fields with blank local values.
2. Integrate the Owner Settings RPC in the frontend and remove direct `parlours` and `business_hours` operations from that path.
3. Add least-data Owner Dashboard read RPC(s), then migrate dashboard hydration.
4. Add service and customer write RPCs. Service deletion must retain historical service snapshots whenever referenced by an appointment.
5. Confirm owner booking RPC remains the only owner appointment write path; verify status-only updates and service snapshots.
6. Migrate publish readiness/publish and logo metadata. Keep Storage credentials server-side and do not create a public bucket policy as a shortcut.
7. Re-scan the entire frontend for direct table calls. Keep only explicitly approved self-only/profile or public catalog access.
8. Only after all paths are migrated, design and apply least-privilege table grants and RLS policies in Dev. Do not blanket-revoke before the frontend is ready.
9. Run regression tests with the existing three Owner IDs and one Customer ID; do not recreate, reset, or delete them.
10. After Dev tests pass, prepare a separate reviewed Production rollout. No Production mutation is included in this work.

## Invariants

- Never change Production during Dev work.
- Never reset Dev or recreate the existing test identities/data.
- Do not rerun migrations 01–05.
- All SECURITY DEFINER RPCs must set a fixed safe search_path, derive the caller from `auth.uid()`, authorize branch/org access server-side, revoke execution from PUBLIC/anon unless intentionally public, and grant only the intended role.
- Customer phone numbers and appointment details must not leak across branches or organizations.
- Do not use client-supplied prices, durations, roles, customer IDs, or ownership as authorization evidence.
- Preserve local data on failed sync; never silently mark pending writes as synced.


## Implementation checkpoint — 2026-12-31

The Owner-side direct PostgREST call sites in the audited frontend have now been migrated to the Migration 06 RPC contracts: profile, parlour settings, seven-day business hours, owner dashboard data, services, branch customers, and publish readiness/action. A subsequent source scan found zero literal `.from("table")` calls in `parlour_saathi_dev.html`. This does not mean table grants/RLS are ready to tighten: the RPC migration is still pending manual execution in Dev, runtime tests are pending, and Storage upload remains a separate unfinished path. Do not change table grants or policies yet.


## Storage follow-up — 2026-12-31

Migration 07 `supabase/dev/07_parlour_logo_storage.sql` is now prepared (not executed). It creates a public business-logo bucket with a 2 MiB image limit and branch-owner/org-owner scoped insert/delete policies. The frontend onboarding logo retry path is wired to upload first, persist the URL through the settings RPC, and only then attempt old-object cleanup. Storage runtime tests remain pending until migrations 06 and 07 are run in Dev. No bucket or Storage policy has yet been created in Supabase.
