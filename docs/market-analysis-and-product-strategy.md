# Parlour Saathi — Market Analysis & Product Strategy

**Research date:** 2 January 2027  
**Product scope:** India-first, mobile-first beauty-parlour discovery, booking, owner operations and WhatsApp-connected customer service.  
**Decision:** Keep Owner and Customer experiences. Defer Manager/Staff workspaces and team administration from the active product roadmap. Preserve existing code, database records and migrations; do not reset or delete them.

## 1. Executive decision

Parlour Saathi should not compete as “another salon calendar” or “another WhatsApp chatbot”. The Indian market already has capable salon-management products, booking marketplaces, WhatsApp automation, customer CRM, reviews, loyalty, reminders and AI features.

The opportunity is to make those capabilities work together for small, independent neighbourhood parlours and their customers:

> **Parlour Saathi helps a customer find and book a suitable nearby parlour — and helps that parlour win, confirm, retain and recover bookings without needing to become a technology expert.**

The proposed strategic wedge is a **hyperlocal, availability-led beauty booking network** connected to a simple owner app and business-specific WhatsApp automation.

The strongest product promise is not “AI”. It is:
- If the preferred parlour is full, help the customer find another suitable nearby parlour for the same service, time and budget.
- If a parlour has a cancellation or an empty slot, help it find an interested customer who has opted in.
- Keep the booking, availability, customer consent and review linked to one trusted record.
- Let a small parlour participate using a simple phone-first workflow, with Marathi/Hindi/English support and no team-management complexity.

This is a differentiated product strategy, not a claim that no competitor has any similar feature. Fresha already offers a large marketplace, live availability, reviews, instant booking, reminders and a waitlist. DINGG and other Indian products offer WhatsApp automation and salon operations. Our differentiation must come from the **combined local network workflow, its reliability, and adoption in underserved neighbourhood parlours**, not from renaming standard features.

## 2. Competitive landscape

Competitor capabilities below are based primarily on public vendor product/pricing pages available on the research date. Vendor adoption and performance claims are not independently audited.

| Competitor | Strong public positioning / capabilities | Implication for Parlour Saathi |
|---|---|---|
| Fresha | Consumer marketplace; nearby discovery; service/pricing/availability profiles; instant booking; reviews; reminders; rebooking; waitlist; booking links; marketplace acquisition fee for new marketplace clients. | We cannot claim discovery, reviews, live booking or waitlists are unique. We need a sharper local problem-solving loop and a model that small Indian parlours trust. |
| DINGG | Indian salon/spa operations: appointments, GST billing, memberships, stock, staff commissions, WhatsApp reminders/campaigns and an AI WhatsApp assistant; vendor says it serves 5,000+ outlets. | A full operations suite and WhatsApp AI are already competitive categories. Avoid trying to win by matching every POS/HR/stock module. |
| Invoay | Entry billing plan; appointments and online booking in higher plan; WhatsApp/SMS reminders; AI receptionist offered as an add-on; multi-branch plan. | Affordable pricing and WhatsApp are not enough by themselves. |
| SalonBill | Low-priced billing/appointments, customer profiles, loyalty, WhatsApp messages, win-back offers and Google booking links. | Basic booking + reminders + loyalty are commoditised. |
| LeadUp | Appointment calendar, GST billing, WhatsApp automation, customer segments, memberships, campaigns and AI-generated campaigns/weekly insights. | “AI insights” and campaign writing are not a defensible differentiator alone. |
| Sevwas | Publicly markets a salon listing/booking marketplace, WhatsApp confirmations and zero booking commission, with monthly plans. | Marketplace + WhatsApp + no commission is already being attempted in India. |
| Meta WhatsApp Business AI | Meta announced Business AI for eligible small businesses in India, in native Indian languages, for answering queries, capturing leads and helping with bookings. | A generic AI responder on WhatsApp is becoming a platform feature. Our value must be the connected parlour catalogue, verified slot inventory, cross-parlour discovery and booking workflow. |

### What is already common

Do not market these as unique on their own:
- Online appointment booking and calendar.
- WhatsApp confirmations, reminders and offers.
- Customer profiles and visit history.
- Ratings/reviews.
- Loyalty points, coupons and memberships.
- AI-generated marketing messages or generic FAQ answers.
- Multiple branches, staff roles, billing and stock modules.

### Where a meaningful opening may exist

1. **Cross-parlour availability matching:** when one parlour cannot serve the requested service/time/budget, find a verified alternative nearby and show the customer the real trade-offs.
2. **Network-wide cancellation recovery:** help fill a newly vacant slot using a permission-based, service/area/time-matched waitlist.
3. **Small-parlour-first onboarding:** owner can publish a trustworthy profile, service menu, prices and hours from a phone with minimal setup and no staff/branch terminology.
4. **One booking record across channels:** a customer booking from the marketplace, a shared booking link or the parlour’s WhatsApp conversation updates the same authoritative availability and appointment record.
5. **Transparent local trust:** verified business identity, clear prices, genuine completed-booking reviews, current availability and clear cancellation rules.
6. **Vernacular and assisted adoption:** Marathi/Hindi/English customer and owner journeys, with simple setup help and a fallback when the owner is not ready for automation.

These are strategic hypotheses to validate in a local pilot, not proven demand yet.

## 3. Target users and their jobs-to-be-done

### Small parlour owner
- Wants more genuine customers, not another complicated dashboard.
- Needs fewer missed calls and repeated “price/time available?” questions.
- Needs to avoid double bookings and empty slots.
- Wants regular customers to return.
- May currently use a paper diary, phone calls and ordinary WhatsApp.
- Needs transparent costs and the ability to pause/override automation.

**Owner promise:** “Appointments, customers, services and new enquiries — manage them easily from your phone. Parlour Saathi helps bring bookings and keeps customers informed.”

### Customer
- Wants a nearby parlour that actually offers the requested service.
- Wants to compare total price, distance, reviews and available time.
- Does not want to call five parlours to find one free slot.
- Wants simple booking, confirmation, reschedule/cancel and reminders.
- May prefer WhatsApp over installing another app.

**Customer promise:** “Find a trusted parlour nearby, compare services and prices, see available times and book easily.”

## 4. The product experience that should make us stand out

### A. Smart Nearby Match — the flagship customer feature

Customer chooses:
- Service (e.g. haircut, facial, waxing, bridal service).
- Preferred date/time or a flexible time window.
- Maximum travel distance (or area).
- Budget range, optional.
- In-parlour or at-home only where a provider explicitly offers it.

Results should rank suitable parlours using transparent factors:
- Service match.
- Real, recently refreshed availability.
- Total price and duration.
- Distance/travel estimate.
- Verified reviews and completed-booking history.
- Customer's stated preferences.

If the selected parlour is unavailable, offer: “This time is full. Here are nearby parlours with this service and available times.” Never imply a booking is confirmed until the selected parlour's slot is atomically reserved and the booking is accepted under the published rules.

### B. Saathi Slot Rescue — fill empty/cancelled slots

- Owner marks a slot available or a cancellation releases it.
- System matches only customers who opted in for that service/area/time/budget.
- Send a limited, relevant notification; do not spam all customers.
- First customer to complete the valid booking flow gets the slot.
- Remove the offer immediately after the slot is taken or expires.
- Track recovered bookings and revenue attributable to the feature.

This is a candidate signature feature: a network-wide, permission-based slot recovery loop connected to Smart Nearby Match.

### C. WhatsApp Booking Companion — business-specific, not a generic AI chatbot

Initial use cases:
- Answer approved FAQs from the parlour's own service menu, prices, hours and policies.
- Share the correct booking link.
- Collect service/date/time preferences.
- Check live availability through the same booking backend.
- Create an enquiry or booking request; confirm only after server-side validation.
- Send permitted confirmations/reminders and post-visit review/rebooking prompts.
- Escalate to the parlour's phone/human when uncertain or requested.

Do not build an unrestricted general-purpose AI assistant as the product. Treat automation as an ancillary customer-service and booking workflow for each parlour. Provide clear human escalation. Follow current WhatsApp Business Platform terms, approved-template rules outside the 24-hour customer-service window, opt-in/opt-out requirements, quality rules and per-message charges. Re-check Meta's live policy and rates before launch because they can change.

### D. Verified reviews and trust

- Only a completed, eligible booking can create a review.
- One review per eligible appointment; edits/moderation rules are explicit.
- Display review count, recency and service context, not just a star average.
- Flag suspicious patterns and provide a fair owner response/appeal process.
- Do not allow paid placement to masquerade as an organic rating.

### E. Customer continuity

- Favourite parlours and services.
- Easy rebooking from prior appointments.
- Customer-controlled preferences and reminders.
- Optional saved beauty-service preferences, with data minimisation and explicit consent.
- No diagnosis or sensitive medical profiling.

### F. Owner Growth Companion

Simple, actionable insights:
- “Tomorrow 2–4 PM has three empty slots.”
- “Five customers who opted in have not visited in 45 days.”
- “Your facial service has more enquiries this week.”
- “This cancelled slot was filled through Saathi Slot Rescue.”

Every insight must be traceable to the owner's own data and lead to a safe action. Do not show vanity charts before data is reliable.

## 5. Business model and adoption

### Adoption first; monetisation after demonstrated value

For the first local pilot:
- Recruit a small cluster of real parlours in one compact area rather than listing a whole city with empty profiles.
- Offer assisted setup and a time-limited founding-partner pilot.
- Keep the basic owner experience affordable and easy to understand.
- Do not charge an undisclosed commission or hide WhatsApp costs.
- Measure whether the platform delivers incremental, completed bookings and recovered slots.

Possible later revenue streams, subject to pilot evidence:
1. Simple monthly subscription for owner operations and marketplace presence.
2. Optional paid automation/message bundles, with Meta/provider charges clearly itemised.
3. Clearly labelled sponsored visibility, never sold as an organic ranking or review.
4. A modest, transparent fee for incremental marketplace-acquired bookings only if parlours accept it and the economics are proven.

Do not decide final prices from competitor price lists alone. Test willingness to pay with real parlour owners after they see actual bookings and time saved. Competitor prices are reference points, not proof of our costs or value.

### Customer acquisition loop

1. Onboard and verify a compact cluster of parlours with accurate services, prices, hours and availability.
2. Give every parlour a shareable booking link and QR code for its counter, WhatsApp status and social profiles.
3. Every completed booking invites a verified review and offers a simple rebook/favourite action.
4. Customers who cannot get their chosen slot can discover another participating parlour.
5. Parlours receive measurable incremental bookings and invite nearby peers.
6. Local customer demand makes the marketplace more useful; more participating parlours improve customer choice.

The cold-start rule: do not launch broad discovery until a small area has enough verified supply and accurate availability to fulfil searches.

## 6. Product roadmap — order of work

### Phase 0 — Protect and simplify the current foundation
- Preserve the current Dev database, users, parlours, bookings, migrations and test records.
- Keep Production untouched.
- Keep Owner and Customer as the only active product experiences.
- Hide/defer Manager, Staff, Team & Access and related onboarding/navigation from the normal MVP flow; do not delete existing data or migrations.
- Complete the current role/security review safely. Migration 24 remains a Dev-only pending security patch; do not merge role-workspace changes or claim the patch is applied until the SQL verification is confirmed.
- Audit the current booking RPC, availability rules, RLS, tenant isolation, review eligibility and customer-account gates before adding marketplace traffic.

### Phase 1 — Reliable core booking and owner operations
- Owner profile, location, hours, services, prices and booking availability.
- Customer search/profile, booking, confirmation, reschedule and cancellation.
- One source of truth for slot availability and appointment state.
- Owner notification and basic operational dashboard.
- Localised, simple, accessible mobile-first UI.

### Phase 2 — Marketplace foundation
- Search by service and location.
- Verified parlour profile, photos, service menu, transparent prices, hours and live availability.
- Distance and relevant filters.
- Atomic booking and clear cancellation policy.
- Reviews tied to completed appointments.
- Basic map/directions and shareable web booking links.

### Phase 3 — Signature network features
- Smart Nearby Match (same service/time/budget across parlours).
- Saathi Slot Rescue (permission-based cancellation/empty-slot matching).
- Favourite/rebook and customer preferences.
- Marketplace conversion and owner-attribution analytics.

### Phase 4 — WhatsApp automation
- Official WhatsApp Business Platform/BSP integration with each parlour's business ownership and consent.
- Approved templates, message ledger, delivery/failure state, opt-out and human escalation.
- FAQ and booking flows grounded in that parlour's current catalogue and live availability.
- Reminders, cancellation updates, review prompts and rebooking prompts.
- Per-parlour message cost visibility and controls.

### Phase 5 — Growth and advanced intelligence
- Owner Growth Companion.
- Customer loyalty/referrals and optional offers.
- Demand and availability insights.
- Sponsored placements with strict disclosure and ranking integrity.
- More languages, accessibility and integrations based on measured demand.

## 7. Technical and safety requirements

- Supabase remains the authoritative store for parlours, services, availability, appointments, reviews and consent.
- Enforce tenant isolation and role/ownership checks in database RPCs/RLS; never rely on hiding a frontend button for security.
- Prevent double booking with a server-side atomic slot reservation/booking transaction and conflict tests.
- Marketplace must not expose private customer data or internal appointment notes to other parlours.
- Reviews must be tied to a completed appointment and protected against duplicate/fake submissions.
- WhatsApp automation must use official, policy-compliant channels; no unofficial WhatsApp Web scraping or session automation.
- Record customer opt-in, opt-out, message purpose, template/category, provider delivery status and per-message cost.
- Give customers clear consent before sharing their request with alternative parlours.
- Share only the minimum enquiry data needed with an alternative parlour; never forward one customer's chat to another business.
- Keep human/phone escalation available; bot uncertainty must not create false booking confirmations.
- Make all automation reversible by the owner.
- Use feature flags and staged Dev Preview releases; do not run new SQL against Production.

## 8. Success metrics — prove value, not feature count

### Marketplace
- Search-to-available-result rate.
- Search-to-booking conversion.
- Percentage of searches successfully matched to another parlour when the first choice is unavailable.
- Booking completion and cancellation rates.
- Median time from search to confirmed booking.

### Parlour value
- Incremental first-time customers attributed to Parlour Saathi.
- Recovered cancelled/empty slots.
- Repeat booking rate.
- Owner time spent handling routine enquiries.
- Active parlours after 30/60/90 days.
- Owner willingness to pay after the pilot.

### Trust and quality
- Verified-review coverage.
- Booking disputes and double-booking rate.
- WhatsApp delivery, opt-out and complaint/block rates.
- Incorrect bot answers and human escalation rate.
- Stale availability incidents.

Do not optimise for app installs, message volume or total listings alone. A small number of active, reliable parlours is more valuable than a large empty directory.

## 9. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Marketplace cold start | Launch one compact locality at a time; onboard enough supply before customer promotion. |
| Stale slot data / double booking | Server-side atomic reservation, expiry, immediate sync and explicit confirmation states. |
| Parlour fears commission or loss of customer | Transparent fee model, clear customer ownership/consent, exportable records and no hidden lead resale. |
| WhatsApp cost or policy changes | Official API/BSP only, visible cost controls, template compliance, human fallback and periodic policy review. |
| Fake reviews | Completed-booking eligibility, one-review-per-appointment, moderation and audit trail. |
| Owners find app complicated | Owner-first navigation; hide team/branch concepts until there is a proven need. |
| AI errors | Ground replies in approved business data; never invent prices/availability; escalate uncertain cases. |
| Privacy leakage between parlours | Explicit consent for alternative matching, minimum data sharing, database-level tenant isolation. |

## 10. Research sources

Sources checked on 2 January 2027. Vendor statements and product metrics are self-published unless noted.

- Fresha marketplace and features: https://www.fresha.com/for-business/features/marketplace
- Fresha marketplace overview: https://www.fresha.com/help-center/knowledge-base/online-presence/597-fresha-marketplace-overview
- Fresha waitlist and online booking setup: https://www.fresha.com/blog/how-to-set-up-an-online-booking-system-for-your-salon
- Fresha pricing and marketplace acquisition fee: https://www.fresha.com/pricing
- DINGG India product: https://dingg.app/in
- Invoay India product/pricing: https://invoay.com/salon-software-india/
- SalonBill product/pricing: https://salonbill.com/
- LeadUp salon product: https://leadup.in/salon
- Sevwas product/pricing: https://sevwas.com/
- Meta Business AI for small businesses in India (14 May 2026): https://about.fb.com/news/2026/05/introducing-business-ai-on-whatsapp-for-small-businesses-in-india/
- Meta WhatsApp Business Messaging Policy (updated 23 September 2026): https://whatsappbusiness.com/policy/
- WhatsApp Business Solution Terms: https://www.whatsapp.com/legal/business-solution-terms/
- Meta business messaging adoption context (91% of online adults in India chat with businesses weekly; Kantar 2025 cited by Meta): https://about.fb.com/news/2025/09/bringing-new-tools-to-help-businesses-boost-engagement-customer-support-and-discoverability/
- India WhatsApp messaging trends (Infobip regional snapshot): https://www.infobip.com/messaging-trends-report/regional-snapshot

## 11. Non-negotiable product principles

1. Build for the small parlour owner first; keep complexity backstage.
2. Keep the customer journey fast: service → nearby options → real slot → confirmed booking.
3. Our signature is the connected local network: discovery + availability + booking + slot recovery + trust.
4. WhatsApp is a channel into the same booking system, not a separate disconnected calendar.
5. No feature ships without a real user problem, a measurable success metric and a safe rollback.
6. Never reset existing project data or touch Production during Dev work.
