# IronGrind V2 panel revision audit (December 5, 2026)

Scope: `v2-revisions` initially at `7f0a92e`, linked Supabase project `wylnofhmnhjswdkumgny`. This is an audit, not an acceptance claim. Docker Desktop was started. Private CLI dumps were saved outside Git at `%TEMP%/irongrind-v2-before-panel-repair-20261205-data.sql` (4,961,481 bytes), `%TEMP%/irongrind-v2-before-panel-repair-20261205-schema.sql` (119,550 bytes), and `%TEMP%/irongrind-v2-before-panel-repair-20261205-auth-data.sql` (21,554 bytes). Auth and public data were restored into an isolated local V2 Supabase database. Local and linked counts matched: 3 Auth users, 58 members, 70 history records, 20 products, 97 sales, 97 sale items, 1,360 logs, and 3 plans. A separate private JSON export contains 131 parsed membership rows. Storage file bytes are not part of this database backup.

| Panel request | Status | Verified evidence / remaining work |
| --- | --- | --- |
| Merge profiles, applications, members | Partial | V2 public catalog has `members` and no `profiles` or `membership_applications`. But member, register, and auth scripts still query `membership_applications`; 70 imported application snapshots are in `members.profile_details.legacy_membership_applications`. Repair all client flows and normalize repeating application records with a proven, lossless mapping before declaring complete. |
| Separate membership plans | Done in schema | `membership_plans` exists; 3 plan rows in the private backup. Browser plan selection remains unverified. |
| Link reports to sales, products, memberships | Partial | `generated_reports`, `sales`, `sale_items`, `products`, `members` exist. Source link and saved report content require a current data and browser check. |
| Full gym address on login | Done in source | `index.html` displays Purok Mangga, Sulangon, Dapitan City, Zamboanga del Norte. Live visual check pending. |
| Track product expiry | Done in schema/source | `products.expiry_date` exists and admin inventory has expiry filter and batch display. Live checkout and expiry rejection pending. |
| Separate admin and other-user login | Done in source | Login role selector and separate role checks exist. Live MFA, staff, and member acceptance pending. |
| Bold Definition of Terms | Partial | Documentation exists, but the submitted manuscript/rendered page was not visually checked in this audit. |
| Update ERD and remove PK/FK labels | Missing | `Documentations/Chapter 3 Diagrams/05-gym-erd-v2-grouped.svg` still includes V1 `membership_applications` and `profiles` links. Regenerate from the actual V2 schema and inspect its labels. |
| Proper normalization | Missing | 70 application snapshots across 47 members are stored as repeated objects in `members.profile_details`. This is appropriate only as an archival copy, not as the operational source for independently changing requests. A lossless normalized request design and backfill are needed. |
| Remove `auth_users` table | Done in V2 public schema | Public catalog has no `auth_users`; Supabase-managed `auth.users` remains for login. |
| Merge attendance scan tables | Done in V2 public schema | `attendance` and `attendance_phone_pairings` exist; no V1 scan-event/session tables were found in the core V2 public catalog. Live scanner and pairing flow pending. |
| Promotional offers and discounted rates | Partial | `membership_plans` and `products` have promo columns; one membership plan currently has a promo. Registration/admin promo code exists. Member renewal/plan-change paths still reference the absent applications table. |

## Recent fixes and dependency audit

- `f6cc827`: admin maps pending V2 member requests using imported snapshot fallbacks. Code path includes plan, price, requested dates, and age derived from DOB. Actual authenticated card rendering is not verified.
- `1c36338`: Approvals selector has All plans, Monthly, Half Month, Walk-in; `renderApprovals` applies it to whichever of the three tabs is active. Renewal and plan-change queues cannot be accepted while their V2 request source is missing.
- `7f0a92e`: remote catalog confirms `staff_pending_membership_requests()` and `review_membership_request(uuid,text)` exist with authenticated execute grants. The first returns pending registrations only. Live staff load/approve/reject, renewal, and plan-change were not tested.
- Frontend table audit: `membership_applications` is referenced by `auth.js`, `register.js`, and `customer.js`, but is absent from linked V2 public schema.
- Member Auth migration: V1 had 52 Auth users; 49 were linked by UUID to a member or membership application, and all 49 mapped uniquely to V2 member rows with no target collisions. One V1 member email collided with a different V2 operator Auth UUID and was excluded. The other 48 V1 Auth users and identities were imported transactionally with the original UUIDs and encrypted password hashes, first on the isolated local V2 restore, then on backed-up live V2. Local comparison found 48/48 exact password-hash matches. Live V2 now has 51 Auth users and 48 valid member links; 10 member rows remain unlinked (nine without V1 Auth linkage and one excluded collision). The 10 have email values, but two share an email with another unlinked member and two match an operator email; do not auto-link or invite these ambiguous records. No email was sent, no password was reset, and sign-in using an original password remains untested.
- Frontend RPC audit: `admin_record_membership_change`, `record_walk_in_sale`, `update_own_member_personal_info`, `list_member_device_approvals`, and `decide_member_device_approval` are referenced but absent remotely. Other RPC signatures, all grants, and complete role policy behavior still need detailed verification.
- RLS is enabled on core public tables. Remote policy review showed member reads on `members`, membership history, attendance, and admin reads on reports/logs. Migration `20261205000002_v2_member_product_catalog.sql` was checked locally, dry-run, and applied to add active-product SELECT for approved linked members. Authenticated member store UI verification is pending.
- The shared browser tool is unavailable in this session. No live admin MFA, staff, or member UI flow, console, or network claim can be made.

## Safe next implementation order

1. Preserve the private SQL backups and local restore; confirm exact source-to-target identity and request counts before any normalization migration.
2. Replace `membership_applications` references with a normalized V2 request model, migrate the 70 imported snapshots losslessly, and implement RLS and staff/admin review for registration, renewal, and plan changes. Keep archival JSON until restore verification succeeds.
3. Restore the five missing frontend RPCs or move their clients to existing secure V2 endpoints. Include member product read access and check all RPC signatures/grants.
4. Update ERD, Definition of Terms, implementation guide, and both defense documents from the verified schema and UI.
5. Deploy, then verify signed-in admin MFA, staff approval/rejection, and member flows on the live domain with browser console/network inspection. Never use imported real requests as destructive test fixtures.
