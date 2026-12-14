# Action Breakdown: eCommerce Sales Tracking (ERD v4)

Source: `.agents/plans/Plan_v4 (latest).md` and `.agents/spec/diagrams/ecommerce_sales_erd_v4.html`
(the HTML diagram is the same mermaid ERD as Plan section 1.1, pre-deviation: it still has `TYPE`,
no `returns.quantity`, no `product.is_active`. The Plan's section 1.2 supersedes it.)

Status: PLANNING ONLY. No code has been written. Sub-agents are not yet defined; the "Owner" column
uses the plan's proposed names as placeholders.

Format follows `.specify/templates/tasks-template.md`: [ID] [P = parallel-safe] [Story] description + path.

## Gates and rules (apply to every task)

- G0: Stage 2 must NOT start until the user says so (e.g. "proceed to Stage 2"). Stop after T-P4 and report.
- Sub-agents edit only the files they own. Plan contract mismatches: stop and report, never silently diverge.
- ERD (Plan 1.1) is frozen. Schema problems go to FINDINGS.md as proposals.
- Run formatter/linter before declaring a phase done; report real command output.

## Phase 0: Spec-kit prerequisites (before any sub-agent work)

- [x] A001 Fill `.specify/memory/constitution.md` (was the unfilled template). Proposed principles drawn from the Plan:
      money is NUMERIC never float; atomic single-statement stock updates; tenancy filter on every query;
      snapshot-at-sale history; prototype-before-production gate; tests prove rules. Approved by user.
- [ ] A002 Run `speckit.specify` to produce `specs/001-ecommerce-sales-tracking/spec.md` from Plan sections 1, 1.4, 1.5.
- [ ] A003 Run `speckit.plan` -> plan.md, data-model.md (from 1.1-1.3), contracts/ (from S3 endpoint tables), research.md (Prisma version quirks).
- [ ] A004 Run `speckit.tasks` using this file as the seed. Split into two features/specs (Stage 1, Stage 2) so the gate is a real boundary.
- [x] A005 Decide the three open spec questions (see "Open questions") or confirm defaults.

## Stage 1: Prisma prototype (`prototype/`)

### Phase P0: Infrastructure (owner: proto-infra)
- [x] P001 `docker-compose.yml` postgres:16 + named volume, runs `docker/init-db.sql`
- [x] P002 [P] `docker/init-db.sql` creating proto, proto_test, app, app_test
- [x] P003 [P] `.gitignore` (node_modules, .env, prototype/generated, python caches, .venv)
- [x] P004 `prototype/` npm init + deps (typescript, tsx, prisma, @prisma/client, @prisma/adapter-pg, pg, dotenv); `prisma init`
- [x] P005 `package.json` (type=module, scripts db:generate/migrate/reset/seed, test, report), `tsconfig.json` strict ESM
- [x] P006 `.env.example`, `.env` (DATABASE_URL, TEST_DATABASE_URL)
- [x] P007 `prototype/lib/prisma.ts` (PrismaPg adapter; switches to TEST_DATABASE_URL when NODE_ENV=test)
- Exit: `docker compose up -d` ok; 4 DBs listed via psql; `npx prisma validate` passes.

### Phase P1: Schema + migration (owner: proto-schema; depends on P0)
- [x] P101 `prisma/schema.prisma`: 12 models, @@map/@map on everything, Decimal(12,2), Timestamptz(6), onDelete Restrict, indexes per 1.3, enums sender_type/metric_type, product_type table, deviations 1-8
- [x] P102 Resolve composite FK inventory(product_id,business_id) -> product; fall back to hand-written SQL if Prisma rejects it; record which in FINDINGS
- [x] P103 `migrate dev --create-only`, hand-append all CHECK constraints (1.3 list), apply
- Exit: validate, reset --force, zero-drift diff, `\d` shows CHECKs/composite FKs/enums/indexes.

### Phase P2: Services + seed (owner: proto-services; depends on P1)
- [ ] P201 `src/errors.ts` (7 error classes)
- [ ] P202 [P] `src/services/metrics.ts` (recordSaleMetrics, recordReturnMetrics)
- [ ] P203 `src/services/orders.ts` createOrder (rule 1.4.1: dedupe, ascending product_id lock order, raw-SQL atomic decrement RETURNING cost, server-side total)
- [ ] P204 [P] `src/services/inventory.ts` receiveStock (weighted avg, raw SQL), setMarketPrice, setMarketPricesBySku, listStale
- [ ] P205 `src/services/returns.ts` createReturn (cumulative qty check, customer from order, atomic restock, metric)
- [ ] P206 `scripts/seed.ts` (2 platforms, 2 businesses, 3 cats, 3 types, 5 customers, 6 products/business w/ inventory, one stale row, orders via createOrder)
- [ ] P207 `scripts/report.ts` (units, revenue, COGS, margin, margin % from line snapshots; stale list)
- Exit: seed then report run clean.

### Phase P3: Scenario tests (owner: proto-tests, must differ from P2 agent)
- [ ] P301..P311 One test file per scenario 1-11 in Plan 3.3 P3 (happy path, snapshots, rejections, concurrency x20 + opposite-order deadlock check, returns, receive stock, market price, staleness, DB constraints via raw SQL, tenancy, migration round trip)
- [ ] P312 Test harness: migrate deploy once, TRUNCATE ... RESTART IDENTITY CASCADE between tests, runner `node --import tsx --test`
- Exit: `npm test` exits 0 or each failure root-caused in FINDINGS.

### Phase P4: Findings + gate (owner: proto-reviewer)
- [ ] P401 `prototype/FINDINGS.md` (8 required sections in order)
- [ ] P402 `prototype/README.md`
- [ ] P403 GATE: report to user (pass/fail counts, top 3 findings, proposed ERD/rule changes) and ask "Proceed to Stage 2?" then STOP.

## Stage 2: FastAPI production (only after user approval; apply approved changes to Plan section 1 first)

### Phase S0: Foundation (owner: foundation)
- [ ] S001 `pyproject.toml`, `Makefile`, `.env.example`, README skeleton
- [ ] S002 [P] `app/core/config.py`, `db.py` (naming convention), `security.py` (401 on bad token), `errors.py` (+ handlers)
- [ ] S003 `app/deps.py` (get_db, get_current_principal, require_admin, Pagination), `app/main.py` (/health, guarded router import)
- [ ] S004 [P] `scripts/mint_dev_token.py`
- Exit: uvicorn starts, /health 200.

### Phase S1: Models + Alembic (owner: models; depends on S0)
- [ ] S101 12 model files + enums.py + __init__.py matching Plan 1.1-1.3
- [ ] S102 alembic async init, env.py wired to Settings/Base.metadata, compare_type
- [ ] S103 autogenerate `0001_initial_schema.py`, hand-review (enums, composite FKs, CHECKs, names), cross-check vs prototype migration.sql
- Exit: upgrade/downgrade/upgrade ok; `alembic check` clean.

### Phase S2: Schemas + services (parallel; depend on S1)
- [ ] S201 [P] `app/schemas/*` (common Page/ErrorResponse; per-entity Create/Update/Read; special cases for Order, Return, Inventory, ReceiveStock, MarketPrice*, Message)
- [ ] S202 [P] `app/services/*` products, inventory, orders, returns, metrics with the fixed signatures; Core UPDATE...RETURNING for decrement/restock/weighted-avg
- Exit: imports clean, ruff passes.

### Phase S3: Routers (parallel x3; depend on S2)
- [ ] S301 [P] routers_a: platforms, categories, product_types, businesses, products, customers
- [ ] S302 [P] routers_b: orders, returns, messages, metrics, `routers/__init__.py` (api_router)
- [ ] S303 [P] routers_c: inventory (static `/inventory/market-prices` declared before `/{product_id}`)
- Exit: /docs renders all routes; no import errors.

### Phase S4: Tests (owner: tests, different agent from S2/S3)
- [ ] S401 `conftest.py` (savepoint-rollback session, get_db override, ASGI client, token helpers, factories)
- [ ] S402 Port prototype scenarios 1-11 to HTTP level
- [ ] S403 Add: auth, tenancy (404 not 403), order HTTP behavior, HTTP concurrency, inventory API, products soft delete, metrics 405, pagination (limit=500 -> 422), migration round trip
- Exit: `pytest -q` green.

### Phase S5: Review + hand-off (owner: reviewer, fresh)
- [ ] S501 `scripts/compare_schemas.py` (structural proto vs app DB; nonzero on diff; list unavoidable diffs)
- [ ] S502 Cross-checks (tables/models/FKs/endpoints in openapi/8 deviations in README)
- [ ] S503 Finish `README.md`
- [ ] S504 Run full Definition-of-Done command list (Plan section 5); final report

## Dependency summary

P0 -> P1 -> P2 -> P3 -> P4 -> GATE -> S0 -> S1 -> (S2 schemas || S2 services) -> (S3 a || b || c) -> S4 -> S5
Parallelism exists only inside S2 and S3. P3 and S4 authors must differ from the code authors.

## Resolved decisions (Plan 1.5, approved)

1. Selling price: `unit_price` snapshots `product.price`; msrp and current_market_price stay reference-only. Zero-cost promo/bundled items use `avg_cost_of_goods = 0.00`.
2. Metrics: metric2/3 reserved at 0 (deferred); order_id/product_id nullable; business_id NOT NULL.
3. Stage 2 gate: serialized 1:many inventory (serial number + condition). Specify in FINDINGS.md.
4. Stage 2 gate: returns restock by serial number and update condition (Sellable, Damaged, DOA). Same schema update.

Pre-Stage 2 schema gate detail is in Plan section 1.6 (spec input for P404, not implemented in Stage 1).

Added Stage 1 work: P208 seed one zero-cost product; P313 scenario: zero-cost sale gives unit_cogs 0.00 and margin = revenue; P404 FINDINGS.md section "Proposed pre-Stage 2 schema update"; P403 gate question must list that update.

## Issues noticed in the Plan (for you to rule on)

- Plan lists only `.env` with a password placeholder; ensure `.env` is gitignored (it is in P003).
- Plan says "eight changes in 1.2" and the table has 8; consistent.
- Plan P1 notes `@updatedAt` doesn't fire on raw SQL; services must set `last_updated` explicitly (already in rule 1.4.1.4).
- Plan assumes Docker and Node 20+ are installed; not yet verified on this machine.
- Plan has no CI/Docker image for the app (explicitly out of scope).
