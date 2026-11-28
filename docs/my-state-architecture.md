# My State architecture

Sprint 1 records what already exists and adds the civic tables the dashboard still lacks. The running API is `backend/node`. It applies `backend/node/src/schema.sql` on startup. `apps/api` and `apps/web` are skeletons and are not on this path. The admin UI is the Vue app in `admin/`. The member app is Flutter in `mobile/`.

## Reused tables

| Need | Existing table |
| --- | --- |
| States and union territories | `lgd_states` |
| Districts, sub-districts, villages | `lgd_districts`, `lgd_sub_districts`, `lgd_villages` |
| Member home state | `employee_profiles.state_lgd_code` |
| Lok Sabha constituencies and results | `lok_sabha_constituencies`, `lok_sabha_candidates`, `lok_sabha_results` |
| Assembly segment votes | `assembly_segments`, `assembly_segment_votes` |
| Constituency winners already imported | `constituency_election_results` |
| Party abbreviations from the Lok Sabha list | `lok_sabha_parties` |
| ECI statistical workbooks | `election_statistical_reports` and related file, sheet, and row tables |
| Scheme catalog and state links | `scheme_catalogs`, `state_scheme_links`, `government_schemes` |
| Places, food, products, facts | `explore_places`, `explore_dishes`, `explore_odop_products`, `explore_fact_topics` |
| Polls | `polls` and ballot tables |
| Staff actions | `audit_logs`, `admin_roles` |

Do not add a second states table. Mandals, taluks, tehsils, and blocks are not the same unit, and this schema does not collapse them into `lgd_sub_districts`.

## New tables

`civic_sources`, `civic_elections`, `civic_election_party_seats`, `civic_parties`, `civic_party_state_units`, `civic_governments`, `civic_manifestos`, `civic_promises`, `civic_promise_reviews`, `civic_budgets`, and `civic_import_jobs`.

Public reads must use `publication_status = 'published'`. Draft and review rows stay out of the member API. A promise status change is written to `civic_promise_reviews` with an evidence summary. No seed rows invent a chief minister, a seat total, a benefit amount, or a manifesto promise.

## Member API

`GET /api/v1/me/state-dashboard` reads the signed-in member's `state_lgd_code`. Seat and district counts come from the LGD and constituency tables. A published `civic_governments` row supplies the head of government and coalition. When that row is absent, the card shows the official portal from `state_government_portals` and the largest party in the latest stored assembly results. It does not invent a chief minister. `POST /api/v1/me/home-state` stores the chosen state and clears the district selection. It does not read device location.

The Flutter My State tab calls that endpoint. Places, food, products, and facts still use `GET /api/v1/me/explore`.

## Income tax e-filing statistics

Public monthly figures from the Income Tax e-filing statistics generator are stored in `income_tax_snapshots`, `income_tax_statistic_rows`, and `income_tax_state_filings`. State names are matched to `lgd_states`. Dadra and Nagar Haveli and Daman and Diu stay as two portal rows and are added together for the combined union territory. `GET /api/v1/me/state-dashboard` includes the member state's filing count. `GET /api/v1/me/income-tax` returns the stored tables. The admin Income tax menu lists the same months at `GET /api/v1/admin/income-tax/snapshots`. Load one month from `backend/node` with `npx tsx src/import-income-tax.ts 2026 Jan`. Load every month in a year range with `npx tsx src/import-income-tax.ts --range 2012 2026`. Months the portal cannot return are skipped.

## Still later

The Next.js state pages, the admin import center, scheduled sync, and AI extraction. Empty civic sections stay empty until a reviewer publishes a sourced record.
