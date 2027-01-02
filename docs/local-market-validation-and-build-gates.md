# Parlour Saathi — Local Market Validation & Build/No-Build Gate

**Prepared:** 2 January 2027  
**Scope:** Desk research and a practical validation plan for a first hyperlocal pilot in Pimpri-Chinchwad / Pune. This is not a completed customer-interview study. Public listings and vendor claims must be verified directly before commercial decisions.

## 1. Decision in one page

Do not build a large feature set merely because competitors have it. The market already has salon booking, calendars, reviews, marketplace discovery, WhatsApp messaging and AI assistants. Parlour Saathi should proceed only if local owner conversations confirm a painful, underserved problem and a small pilot proves owners and customers will use the solution.

**Current recommendation: continue cautiously with validation, pause expansion of feature scope.** Preserve the existing app and database. Do not restart, delete data, run migrations, or deploy to Production as part of this validation.

### What is already competitive / not unique

| Product | Publicly stated capabilities relevant to our scope | Strategic consequence |
|---|---|---|
| Fresha | Nearby beauty/wellness marketplace, searchable profiles, services/prices/availability, online booking, reviews, reminders, rebooking and marketplace acquisition fee for new clients. | Nearby discovery, reviews and booking are not unique. |
| DINGG | Indian salon operations, appointments, GST billing, memberships, stock, owner app, WhatsApp reminders/campaigns and WhatsApp AI booking assistant. | Generic WhatsApp automation and all-in-one salon software are not a gap by themselves. |
| Invoay | Billing, client records, appointments/online booking by plan, WhatsApp reminders, and an AI receptionist add-on. Public India pricing starts at a low monthly equivalent on annual billing. | Affordable software and WhatsApp add-ons are already offered. |
| Salonist / Zylu / Glova / da Salon Partner | Publicly market combinations of salon management, online booking, WhatsApp, local discovery/marketplace, and in some cases low/no booking commission. | Even the broad “marketplace + owner app + WhatsApp” bundle is not automatically unique. |

Vendor claims and pricing are self-published, may vary by plan/region and must be checked directly. Do not compare one vendor's headline price with another's without checking billing period, GST, message fees, onboarding, commission and plan limits.

## 2. Potential gap worth validating

The strongest hypothesis is not another salon calendar. It is a **small-neighbourhood booking network that makes real availability useful across multiple independent parlours**:

1. Customer requests a service, date/time window, distance and optional budget.
2. The app returns only parlours that offer that service and have a recently verified available slot.
3. If the first choice is full, the customer can explicitly allow a nearby alternative.
4. The customer sees which parlour will receive the enquiry and what information is shared.
5. A booking is confirmed only after the selected parlour's server-side booking system accepts and reserves the slot.
6. If a cancellation opens a slot, the owner can offer it only to customers who opted in for that service/time/area.

This is a hypothesis, not a proven unique feature. Competitors may have some waitlist, marketplace or availability functions. We must test whether the **cross-business fallback + reliable shared booking record + small-parlour assisted onboarding** is materially better for a specific local segment.

## 3. First locality: why start small

Public business listings in Pimpri-Chinchwad show a pool of independent beauty parlours across Pimpri Colony, Pimple Gurav, Pimple Saudagar, Chinchwad, Wakad and nearby localities. Public listing data alone does not establish that a business is independent, uses a paper diary, lacks software, wants a marketplace, or will pay.

Do not attempt to launch all of Pune. Pick one compact cluster only after confirming:
- 5–8 parlours are willing to share accurate services, prices, hours and availability.
- At least 3 owners agree to try a simple booking workflow for a short pilot.
- Customers in that locality actually want to compare availability rather than simply call their known parlour.
- Owners accept the customer-data sharing and cancellation rules.

A marketplace with many empty or stale listings is worse than a small, accurate cluster.

## 4. What to ask owners (short, non-leading interview)

Do not start by pitching AI or showing a feature list. Ask about the last real working week.

1. How do customers usually book today — walk-in, phone, WhatsApp, diary, another app?
2. In the last seven days, how many calls/messages asked about price or availability?
3. What happens when you are busy with a customer and cannot answer?
4. How do you prevent two people being booked for the same time?
5. How often do cancellations leave an empty slot? What do you do to fill it?
6. Do customers ask for a service/time you cannot provide? What happens then?
7. Which app or method have you tried? What did you dislike or stop using, and why?
8. What would make you trust a new booking app with your calendar and customer details?
9. Would you allow a customer to be shown another nearby parlour if you are full? Under what conditions?
10. What measurable result would make a small monthly fee worthwhile — new customers, fewer missed calls, fewer no-shows, filled cancellations, or saved time?

Record exact words, current workflow, frequency, workaround, willingness to pilot and willingness to pay. Do not interpret polite interest as demand.

## 5. Customer validation questions

1. When you need a facial/waxing/hair service, how do you choose a parlour?
2. Do you call one known parlour or compare multiple nearby parlours?
3. What matters most: distance, price, reviews, service quality, available time, or a known beautician?
4. Have you recently been unable to get your preferred time? What did you do?
5. Would you book a different nearby parlour if the app showed its price, genuine reviews and a confirmed slot?
6. What details would you need before allowing your request to be shared with another parlour?
7. Would you prefer a web link, an app, or WhatsApp?

Do not assume customers want to install an app. Test a shareable web booking link and WhatsApp entry point.

## 6. Build / no-build gates

### Gate A — before building cross-parlour matching
Proceed only if owner interviews show a real, recurring problem with missed enquiries, empty slots or customers being turned away, and customer interviews show willingness to try another nearby parlour.

### Gate B — before enabling marketplace booking
Require:
- Accurate, owner-maintained services, prices and business hours.
- Availability from the authoritative backend, not guessed from public hours.
- Server-side atomic reservation and concurrency tests.
- Clear pending vs confirmed booking states.
- Customer consent before sharing an enquiry with an alternative parlour.
- Database-level tenant isolation and privacy checks.

### Gate C — before WhatsApp automation
Require:
- Official WhatsApp Business Platform or approved provider integration.
- Each parlour controls its business number and grants access.
- Verified webhook, inbound message processing, outbound delivery status and approved templates.
- Consent, opt-out, human handoff, message-cost visibility and owner pause switch.
- Booking actions use the same server-side availability and booking logic as the marketplace.
- Never claim that the current manual click-to-WhatsApp feature is automation.

### Gate D — before charging
Require completed bookings and repeat use, not sign-ups. Test a transparent fixed pilot/subscription against willingness to pay. Itemise WhatsApp/provider costs and any marketplace fee. Do not copy competitor pricing blindly.

## 7. Pilot scorecard

Track weekly:
- Number of owners interviewed; number agreeing to a pilot.
- Active parlours with complete and accurate catalogue/hours.
- Searches that return at least one genuinely available slot.
- Searches where the preferred parlour is full but an alternative is accepted.
- Search-to-booking conversion and confirmed booking completion.
- Stale-availability incidents and double-booking incidents (target: zero).
- Cancelled slots successfully refilled.
- New customers attributed to the platform.
- Repeat bookings within 30/60 days.
- Owner time saved / missed enquiries reduced.
- Customer complaints, privacy concerns and opt-outs.
- Owner willingness to continue and pay after the pilot.

Suggested initial decision threshold (a pilot hypothesis, not an industry benchmark): 5–8 onboarded parlours in one compact locality, at least 3 actively using bookings each week, zero double-booking incidents, and clear evidence of completed incremental bookings or recovered slots before widening the area.

## 8. What we should build next — and what to pause

### Keep / improve
- Existing Owner and Customer experiences.
- Existing owner catalogue, prices, bookings and settings.
- Existing customer Explore, parlour details and reviews foundation.
- Safe, service-first search using existing published parlour and service data, once backend query and security are verified.

### Do not build yet
- Manager/Staff workspaces or team administration.
- A large AI chatbot with broad conversational abilities.
- Billing, inventory, payroll, memberships or complex POS parity with DINGG/Invoay.
- A city-wide marketplace before local supply is verified.
- Loyalty points, gamification, sponsored ranking or complex analytics before repeat usage exists.
- Any cross-parlour data sharing before explicit consent and tenant-isolation review.

### Existing safety blockers remain
- Dev migrations 18 (registered-customer booking enforcement), 19 (registered-customer history/cancellation/review enforcement), and 24 (Manager private-note redaction) are still pending according to the project execution record. Migration 08 also remains blocked pending its documented prerequisites. Hiding Manager UI is not a database security fix, and frontend account checks do not replace the pending database enforcement.
- Audit booking RPC, RLS, review eligibility and tenant isolation before public marketplace traffic.
- Keep Production untouched. No SQL execution is part of this document or validation work.
- Existing test accounts, parlours, appointments and migrations must be preserved.

## 9. Current local discovery sample — leads, not endorsements

Public search surfaced beauty-parlour listings in the Pimpri-Chinchwad region, including Pimpri Colony, Pimple Gurav, Pimple Saudagar, Chinchwad, Wakad and Moshi. These listings can help form a research sample, but must be contacted and verified before being treated as potential pilot partners. Public ratings, hours and service descriptions can be stale or incomplete. No business is represented as having agreed to participate.

## 10. Sources checked 2 January 2027

- Fresha marketplace: https://www.fresha.com/for-business/features/marketplace
- Fresha pricing: https://www.fresha.com/pricing
- Fresha new-client marketplace fee: https://www.fresha.com/help-center/knowledge-base/billing-and-fees/101357-about-the-marketplace-new-client-fee
- DINGG India: https://dingg.app/in
- DINGG comparison: https://dingg.app/in/compare-salon-software
- Invoay India pricing and features: https://invoay.com/salon-software-india/
- India competitor comparison (secondary editorial source; vendor claims should be cross-checked): https://blog.dasalon.com/menu/business/salon-software/blog/best-salon-software-india
- Meta WhatsApp Business Policy: https://whatsappbusiness.com/policy/
- Meta WhatsApp Business Platform: https://developers.facebook.com/docs/whatsapp/


## 12. Expanded desk research — India pricing and Pune listing sample (2 January 2027)

### Published competitor pricing (check again before commercial decisions)

| Product | Publicly displayed price / model | What the public page says is included | Implication |
|---|---|---|---|
| Zylu | Lite ₹799 monthly / ₹625 monthly equivalent billed annually; Standard ₹2,499 monthly / ₹1,999 annual equivalent; GST extra | Lite: booking site, client records, billing, 4 staff and 300 bookings/month. Standard adds unlimited bookings, reminders/marketing, loyalty, memberships and WhatsApp API subscription. | A low-cost Indian salon product already targets smaller operators. |
| Glova | Starter ₹449/month (₹5,389 yearly); Pro ₹899/month (₹10,789 yearly); Business ₹1,799/month (₹21,589 yearly) | Starter lists booking, client records and 300 WhatsApp messages/month; higher tiers include WhatsApp booking and multi-location options. | “Affordable + WhatsApp + booking” is not a defensible unique position. |
| Invoay | Start ₹8,089/year + GST (about ₹674/month); Grow ₹16,189/year + GST (about ₹1,349/month); Expand ₹26,989/year + GST (about ₹2,249/month/branch). Wabixo AI WhatsApp add-on from ₹7,670/year + GST. | Start includes billing/client/stock; Grow adds appointments/calendar, memberships and WhatsApp reminders; Expand adds online booking/loyalty and branches. | Bundled total cost and which tier includes online booking must be explained transparently. |
| DINGG | Demo-led annual subscription; no fixed public price on India page | Vendor states 5,000+ outlets across 300+ Indian cities; bookings, billing, WhatsApp AI, CRM, memberships, stock and reporting. | A strong Pune-based competitor with local sales/support presence. |
| Fresha | Current pricing page shows Independent/Team plans and marketplace fee rules; regional terms apply. Its help page says the new-client fee currently applies only in listed countries, not India. | Marketplace discovery, online booking, availability and business tools. | Do not claim Fresha charges a marketplace new-client fee in India based on its global headline rate; current help page excludes India. |

**Pricing note:** Annual monthly-equivalents are not monthly cancellable prices. Taxes, message credits, payment gateway charges, onboarding and limits vary. Compare the full first-year cash outlay and the exact workflow, not just the headline monthly equivalent.

Official pricing / product sources:
- Zylu: https://zylu.co/pricing/
- Glova: https://glova.app/business
- Invoay: https://invoay.com/salon-software-india/
- DINGG India: https://dingg.app/in
- Fresha pricing: https://www.fresha.com/pricing
- Fresha country-specific marketplace fee eligibility: https://www.fresha.com/help-center/knowledge-base/billing-and-fees/101357-about-the-marketplace-new-client-fee
- DINGG WhatsApp product: https://dingg.app/in/features/whatsapp-for-salons

### Pune / PCMC public-listing sample

A structured public business search surfaced multiple businesses across Wakad, Pimple Saudagar, Pimpri Colony and Kothrud. This confirms there is a visible local salon ecosystem to map; it does **not** prove any business is an independent small parlour, is unhappy with its current tools, or is willing to join a new marketplace.

| Locality | Publicly listed example | Public listing signal (search snapshot) |
|---|---|---|
| Wakad | B Tanish Salon (Women Only) | Business listing found; no review count returned in this result. |
| Wakad | 24K Springs Salon | 4.8 rating; 675 reviews. |
| Wakad | Tanaya Hair & Beauty Salon | 4.7 rating; 496 reviews. |
| Wakad | LookWell Salon | 4.9 rating; 585 reviews. |
| Wakad | Biilza Unisex Salon | 4.9 rating; 546 reviews. |
| Pimple Saudagar | Dezire Unisex Salon | 4.7 rating; 604 reviews. |
| Pimple Saudagar | The Kashid's Unisex Salon | 4.8 rating; 610 reviews. |
| Pimple Saudagar | Lakme Salon | 4.5 rating; 1,054 reviews. |
| Pimpri Colony | K Beauty Lounge & Academy | 4.9 rating; 750 reviews. |
| Kothrud | Apple Unisex Salon | 4.8 rating; 4,547 reviews. |
| Kothrud | Atmos Unisex Salon | 4.9 rating; 1,925 reviews. |
| Kothrud | Dreams Beauty Parlour | 4.9 rating; 405 reviews. |
| Kothrud | Magic Touch Ladies Beauty Salon | 4.9 rating; 422 reviews. |

Ratings and review counts are platform snapshots, not independently audited quality measures; they can change. The search sample skews toward visible and reviewed businesses, so it likely under-represents the smallest lane-level parlours that may be our intended segment. Do not scrape or republish personal reviewer details. A separate local field-research sample should distinguish chain/franchise, established independent salon, and small owner-operated parlour before choosing a pilot cluster.


### Existing Parlour Saathi code: verified baseline for the next build step

A read-only inspection of the current `parlour-saathi-owner-customer-focus` source branch confirms:

- Customer Explore currently loads only published parlour directory entries.
- The current public directory RPC `list_public_parlours_v2` searches parlour name, area, city and address, and returns only public location/profile fields.
- The selected parlour's active service catalogue and opening hours are loaded separately through `get_public_parlour_catalog`.
- Busy appointment intervals are loaded separately for one selected parlour/date through `get_public_busy_slots`.
- The existing customer search therefore does **not** yet search across all parlours by service, price and requested date/time.
- The existing booking RPC is intended to re-check service availability, business hours and overlapping bookings server-side. Its exact current installed definition and database migration state still need Dev verification before network-wide slot matching is safe.
- The UI currently contains a useful “if preferred parlour is full, search another nearby parlour” hint, but the search itself is still text-based; a hint is not a cross-parlour matching engine.

**Next engineering slice (not yet implemented):** build a service-first search against published parlours using a narrowly scoped server-side read RPC that returns only public parlour/service fields and does not expose customer records or appointment IDs. The initial version should rank/filter by service, locality/distance and published price. Date/time availability must be labelled as “request/needs confirmation” until a safe server-side slot check is verified; do not present a guessed free slot as guaranteed. Cross-parlour instant booking is a later step after atomic booking and security verification.

This keeps the first new feature useful while avoiding a fake “live availability” promise.

### What this changes in the strategy

1. **Do not compete on low price alone.** Competitors already publish entry prices around ₹449–₹799/month, with annual billing and feature/usage limits.
2. **Do not compete on “WhatsApp AI” alone.** DINGG, Invoay/Wabixo, Glova and Zylu already market WhatsApp booking or automation.
3. **Do not compete on generic marketplace listings alone.** Fresha and other Indian providers already offer discovery/listing and booking.
4. **Potential wedge remains local network liquidity:** make a small set of participating independent parlours genuinely bookable with accurate shared discovery and consent-based alternatives, rather than merely listing hundreds of businesses with stale details.
5. **Onboarding may be the differentiator:** assisted catalogue setup, simple owner controls, no complicated staff/stock/billing modules at first, and a clear way for an owner to pause availability or stop receiving requests.
6. **Trust and availability are product features:** show “last confirmed” or “request pending” accurately; never show a slot as guaranteed unless the server has reserved it.
7. **A first pilot should not begin with high-review chains.** Map and classify smaller owner-operated businesses separately; public listing data alone cannot identify them reliably.

### Public WhatsApp rules that affect implementation

Use the official WhatsApp Business Platform or an approved provider. Capture clear opt-in by message category, retain consent evidence, make opt-out simple and effective, and avoid sending unsolicited promotions. WhatsApp's policy says people should expect the messages they receive and businesses should clearly explain opt-in and opt-out. Message pricing and templates must be included in the product's cost and UX design.
- Policy: https://whatsappbusiness.com/policy/
- Platform docs: https://developers.facebook.com/docs/whatsapp/

## 11. Final product decision

Parlour Saathi should earn the right to build advanced features by proving one small local workflow first:

**A customer finds a real available slot nearby, books it without calling multiple parlours, and the parlour receives a genuine new or recovered appointment.**

If interviews and the pilot do not prove this value, narrow or pivot the product rather than adding more features.