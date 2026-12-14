# Plan: eCommerce Sales Tracking (ERD v4 with serialized inventory), Prisma Prototype then FastAPI Production

This plan is written for an orchestrator agent. It has two stages separated by a hard gate:

| Stage | Purpose | Stack | Output |
|---|---|---|---|
| **Stage 1: Prototype** | Quickly validate the v4 schema, **including the serialized inventory shape**, and the business rules against a real database | TypeScript, Node, **Prisma ORM**, PostgreSQL. No HTTP layer. | `prototype/` plus `prototype/FINDINGS.md` |
| **Stage 2: Production** | Production-capable service built from the validated design | Python, FastAPI, SQLAlchemy 2.0 async, Pydantic v2, **Alembic**, PostgreSQL | `app/`, `alembic/`, `tests/` |

## 0. Rules for the orchestrator

1. Execute Stage 1 completely. Then **stop at the gate (section 3.7) and report to the user.** Do not start Stage 2 until the user explicitly approves, for example "proceed to Stage 2".
2. Sub-agents own the files listed for them and must not edit files owned by another sub-agent. Parallel work is allowed only where the plan says so.
3. If a contract in this document turns out to be wrong or contradicts what you observe, stop and report it. Do not silently diverge.
4. Do not change the ERD in sections 1.1 and 1.2 on your own. Schema problems discovered in Stage 1 go into `FINDINGS.md` as proposals for the user to approve.
5. Run formatters and linters before reporting any phase complete. Report real command output, not summaries of what you believe happened.
6. If a file owned by a phase already exists in the repository (for example the P0 files), do not recreate it. Verify it against the phase specification and apply only the follow-ups the phase lists.

---

## 1. Shared reference (applies to both stages)

### 1.1 Source-of-truth ERD (v4 with serialized inventory, approved by the user)

```mermaid
erDiagram
  SALES_PLATFORM { int platform_id PK
    string platform_name
    string website_url }
  BUSINESS { int business_id PK
    string business_name
    int platform_id FK }
  CUSTOMER { int customer_id PK
    string customer_name
    string email
    string phone }
  CATEGORY { int category_id PK
    string category_name }
  TYPE { int type_id PK
    string type_name }
  PRODUCT { int product_id PK
    string product_name
    string description
    decimal price
    int business_id FK
    int category_id FK
    int type_id FK }
  INVENTORY { int inventory_id PK
    string sku UK
    string serial_number UK
    item_condition condition
    int quantity_on_hand
    decimal avg_cost_of_goods
    decimal msrp
    decimal current_market_price
    datetime last_updated
    int business_id FK
    int product_id FK }
  ORDERS { int order_id PK
    date order_date
    decimal total_amount
    int business_id FK
    int customer_id FK }
  ORDER_PRODUCT { int order_id PK, FK
    int inventory_id PK, FK
    int product_id FK
    int quantity
    decimal unit_price
    decimal unit_cogs }
  RETURNS { int return_id PK
    date return_date
    string reason
    int business_id FK
    int customer_id FK
    int order_id FK
    int inventory_id FK }
  METRICS { int metric_id PK
    string metric_type
    int metric1_count
    int metric2_count
    int metric3_count
    datetime last_updated
    int order_id FK
    int business_id FK
    int product_id FK }
  MESSAGES { int message_id PK
    date message_date
    string content
    string sender_type
    int business_id FK
    int customer_id FK }

  SALES_PLATFORM ||--o{ BUSINESS : hosts
  BUSINESS ||--o{ PRODUCT : lists
  BUSINESS ||--o{ INVENTORY : stocks
  BUSINESS ||--o{ ORDERS : receives
  BUSINESS ||--o{ RETURNS : processes
  BUSINESS ||--o{ MESSAGES : exchanges
  BUSINESS ||--o{ METRICS : aggregates
  CUSTOMER ||--o{ ORDERS : places
  CUSTOMER ||--o{ RETURNS : requests
  CUSTOMER ||--o{ MESSAGES : sends
  CATEGORY ||--o{ PRODUCT : classifies
  TYPE ||--o{ PRODUCT : types
  PRODUCT ||--o{ INVENTORY : stocked_as
  INVENTORY ||--o{ ORDER_PRODUCT : sold_as
  ORDERS ||--o{ ORDER_PRODUCT : contains
  PRODUCT ||--o{ ORDER_PRODUCT : included_in
  ORDERS ||--o{ METRICS : tracks
  ORDERS ||--o{ RETURNS : originates
  ORDER_PRODUCT ||--o{ RETURNS : returned_via
  PRODUCT ||--o{ METRICS : measured_by
```

The diagram shows structure. Column-level additions from section 1.2 that are not drawn here include `product.is_active`, `returns.quantity`, and `returns.returned_condition`. The relationship `PRODUCT ||--o{ ORDER_PRODUCT` is enforced through the composite foreign key from `order_product` to `inventory` (deviation 11), not through a second direct foreign key.

### 1.2 Deliberate deviations and additions to the ERD

Implement these in both stages and record each in the relevant README. They fix gaps found while designing the application.

| # | Change | Reason |
|---|---|---|
| 1 | Table `TYPE` becomes `product_type` (PK stays `type_id`, name stays `type_name`; `product.type_id` unchanged) | `type` shadows a Python builtin and is awkward in several databases |
| 2 | Add `returns.quantity INT NOT NULL CHECK (quantity > 0)` | The rule "cannot return more than was purchased" needs a quantity |
| 3 | Add `product.is_active BOOLEAN NOT NULL DEFAULT true` | Products with order history are soft-deleted, never hard-deleted |
| 4 | `order_date`, `return_date`, `message_date` are `timestamptz` with default `now()` | A superset of `date`; makes ordering and range filters reliable |
| 5 | `customer.email` is `NOT NULL UNIQUE` | Prevents duplicate customers |
| 6 | `inventory.product_id` is **not** unique: one product has many inventory rows (for example New, Open-Box, Used). `UNIQUE (business_id, sku)`. SKU is **distinct per condition variant**, so each SKU resolves to exactly one row. | Revises the earlier one-stock-record-per-product rule. Keeps repricing by SKU unambiguous. |
| 7 | `inventory` has a composite FK `(product_id, business_id)` referencing `product(product_id, business_id)`, so an inventory row must belong to its product's own business. This needs `UNIQUE (product_id, business_id)` on `product`. | Removes the redundancy risk of carrying `business_id` on both tables |
| 8 | `order_product.unit_cogs` is `NUMERIC(12,2) NOT NULL CHECK (unit_cogs >= 0)`, a **per-unit** snapshot of `inventory.avg_cost_of_goods` at the time of sale | Historical margins must not change when average cost later drifts |
| 9 | Add `inventory.serial_number` (nullable text). A row with a serial number is **serialized** (one physical unit); a row without one is **bulk** (fungible units). `UNIQUE (business_id, serial_number) WHERE serial_number IS NOT NULL` (partial unique index) and `CHECK (serial_number IS NULL OR quantity_on_hand IN (0, 1))`. | Individual items are tracked by serial number |
| 10 | Add `inventory.condition`, native enum `item_condition` (`new`, `open_box`, `used`, `damaged`, `doa`), NOT NULL, default `new`. `quantity_on_hand` counts **sellable units only**. Sellable conditions are `new`, `open_box`, `used`. | A non-sellable unit stays on record without counting as stock |
| 11 | `order_product` gains `inventory_id`. Its PK becomes `(order_id, inventory_id)`. `product_id` stays, and a composite FK `(inventory_id, product_id)` referencing `inventory(inventory_id, product_id)` guarantees they agree. This needs `UNIQUE (inventory_id, product_id)` on `inventory`. | A sale line names the exact stock row; product-level reporting stays simple |
| 12 | `returns.product_id` is replaced by `returns.inventory_id`, with composite FK `(order_id, inventory_id)` referencing `order_product(order_id, inventory_id)`. Add `returns.returned_condition` (`item_condition`, NOT NULL), the condition assessed when the item came back. | The returned unit is identified exactly; the product is reachable through the order line |

### 1.3 Types, constraints, indexes (identical in both stages)

- Money columns are `NUMERIC(12,2)`. Never float.
- Native Postgres enums: `sender_type` (`business`, `customer`), `metric_type` (`sales`, `returns`), and `item_condition` (`new`, `open_box`, `used`, `damaged`, `doa`).
- Sellable conditions (a constant in code, not a column): `new`, `open_box`, `used`.
- CHECK constraints: `order_product.quantity > 0`, `order_product.unit_price >= 0`, `order_product.unit_cogs >= 0`, `returns.quantity > 0`, `orders.total_amount >= 0`, `product.price >= 0`, `inventory.quantity_on_hand >= 0`, `inventory.avg_cost_of_goods >= 0`, `inventory.msrp >= 0`, `inventory.current_market_price >= 0`, and `inventory (serial_number IS NULL OR quantity_on_hand IN (0, 1))`.
- Partial unique index: `inventory (business_id, serial_number) WHERE serial_number IS NOT NULL`.
- Composite foreign keys:
  - `inventory (product_id, business_id)` referencing `product (product_id, business_id)`
  - `order_product (inventory_id, product_id)` referencing `inventory (inventory_id, product_id)`
  - `returns (order_id, inventory_id)` referencing `order_product (order_id, inventory_id)`
- Every FK uses `ON DELETE RESTRICT`. Nothing cascades.
- Index every FK column, plus `orders.order_date`, `returns.return_date`, `messages.message_date`, composite `(business_id, order_date)` on `orders`, and `inventory.last_updated`.
- Physical table and column names are the ERD's snake_case names (with the deviations above). Both stages must produce the same physical schema so Stage 2 can be compared against Stage 1.

### 1.4 Business rules (authoritative; both stages implement and test these)

1. **Create order** (one transaction). Input: `customerId` and `items: [{ inventoryId, quantity }]`. The caller names the exact inventory row for each line.
   1. Reject duplicate `inventory_id`s in one request (`DuplicateItemError`).
   2. Process items in ascending `inventory_id` order, which gives a consistent lock order and avoids deadlocks.
   3. For each item, read the inventory row and its product scoped to the business. Raise `InventoryNotInBusinessError` if the row is missing or owned by another business, `InactiveProductError` if the product's `is_active` is false, and `InventoryNotSellableError` if the row's condition is not sellable. These reads exist for clear error messages only. The statement in step 4 is the authority.
   4. Decrement stock with a **single atomic statement** that also returns the cost: `UPDATE inventory SET quantity_on_hand = quantity_on_hand - :q, last_updated = now() WHERE inventory_id = :i AND business_id = :b AND quantity_on_hand >= :q AND condition IN ('new', 'open_box', 'used') RETURNING product_id, avg_cost_of_goods`. Zero rows updated means `InsufficientStockError` (HTTP 409). No read-then-write.
   5. Snapshot `unit_price` from the line's `product.price` and `unit_cogs` from the returned `avg_cost_of_goods`. The line's `product_id` comes from the returned row.
   6. Compute `total_amount = sum(quantity * unit_price)` server-side. Clients never send prices, costs, or totals.
   7. Insert the order and its lines, then record `sales` metrics (rule 4).
   8. Any failure rolls back everything, including stock decrements.
2. **Create return.** Input: `{ inventoryId, quantity, reason, condition? }`.
   1. The order must belong to the business, and the `(order_id, inventory_id)` line must exist.
   2. Lock the order line first (`SELECT ... FROM order_product WHERE order_id = :o AND inventory_id = :i FOR UPDATE`), then sum prior returns for that line. Cumulative returned quantity must not exceed the purchased quantity (`ReturnQuantityExceededError`). The lock serializes concurrent returns against the same line.
   3. `customer_id` is taken from the order, never from the client.
   4. **Serialized row** (`serial_number IS NOT NULL`): `condition` is required (`ConditionRequiredError`). Update the row with one atomic statement: `UPDATE inventory SET condition = :c, quantity_on_hand = quantity_on_hand + CASE WHEN :c IN ('new', 'open_box', 'used') THEN :q ELSE 0 END, last_updated = now() WHERE inventory_id = :i AND business_id = :b`. A sellable condition makes the unit sellable again. A non-sellable condition (`damaged`, `doa`) keeps the record, updates its condition, and leaves `quantity_on_hand` unchanged, so the unit never counts as sellable stock.
   5. **Bulk row:** `condition` must be omitted (`ConditionNotApplicableError`). Add the quantity back with one atomic `UPDATE ... SET quantity_on_hand = quantity_on_hand + :q, last_updated = now()`. `returned_condition` is recorded as the row's current condition.
   6. Insert the return with `returned_condition`, then record `returns` metrics (rule 4). Average cost is not recalculated on restock. Returns are allowed regardless of `product.is_active`.
3. **Receive stock** (bulk rows only). Input: `{ inventoryId, quantity, unitCost }`. A serialized row raises `SerializedInventoryError`. `new_avg = (old_qty * old_avg + recv_qty * unit_cost) / (old_qty + recv_qty)`, rounded to 2 decimals, applied in one atomic statement together with the quantity increase and `last_updated`. If `old_qty + recv_qty` is zero, reject the request.
4. **Metrics:** append-only. A sale inserts one row per order line (`metric_type='sales'`, `metric1_count = quantity`, `product_id` from the line). A return inserts one row (`metric_type='returns'`, `metric1_count = quantity`, `product_id` from the order line). `last_updated` is set explicitly.
5. **Inventory freshness:** `last_updated` changes on every write to an inventory row (creation, stock change, price change, cost change, condition change). An inventory row is **stale** when `now() - last_updated` exceeds `INVENTORY_STALE_AFTER_HOURS` (default 24). Staleness is reported, never blocking.
6. **Margins:** line COGS = `quantity * unit_cogs`; line margin = `quantity * (unit_price - unit_cogs)`. Both are computed from the order line snapshots only, never from live inventory.
7. **Products:** deactivate by setting `is_active = false`. No hard delete. Inventory rows of an inactive product cannot be sold (rule 1.4.1.3) but can still receive returns.
8. **Tenancy:** every query on a business-owned table is filtered by the acting business. Looking up another business's row behaves exactly like a missing row.
9. **Create inventory row.** Input: `{ productId, sku, serialNumber?, condition?, quantityOnHand?, unitCost, msrp, currentMarketPrice }`. The product must belong to the business. A serialized row (`serialNumber` given) holds exactly one unit: `quantityOnHand` defaults to 1 and must be 0 or 1. A bulk row defaults to 0. `unitCost` becomes `avg_cost_of_goods`. For a serialized row it is the unit's exact cost, including `0.00` for bundled, gifted, or promo items. `last_updated` is set on creation.

### 1.5 Resolved decisions

Decided by the user (advice from Gemini-Neon, accepted). This revises the previous revision of this plan, which deferred serialized inventory to a separate pre-Stage 2 schema gate. **There is no longer a separate pre-Stage 2 schema update.** The schema in 1.1 to 1.3 is the one Stage 1 builds and Stage 2 ports.

- **Selling price source and $0.00 cost basis (Resolved).** `order_product.unit_price` snapshots `product.price` (the deliberate listing/asking price). `inventory.msrp` (launch reference) and `inventory.current_market_price` (live market comp for repricing and staleness) remain separate reference fields and never feed `unit_price`. Bundled, gifted, or evaluation-promo items with no purchase price are recorded with `avg_cost_of_goods = 0.00`, which flows directly into `order_product.unit_cogs` on sale (line margin then equals line revenue).
- **Metrics semantics (Deferred).** `metric2_count` and `metric3_count` stay reserved at 0. `metrics.order_id` and `metrics.product_id` stay nullable; `business_id` is NOT NULL. Custom metric definitions will be finalized later.
- **Serialized, 1:many inventory (Resolved, in Stage 1 scope).** One `product` row maps to many `inventory` rows to separate item condition (for example New vs Used vs Open-Box). Individual items are tracked by serial number and condition. Stage 1 builds this shape directly (deviations 6 and 9 to 12).
- **Restock on return and condition tracking (Resolved, in Stage 1 scope).** A return always refills the returned item into inventory. For serialized units the serial number identifies the unit and its condition is updated (for example sellable, `damaged`, `doa`) instead of the record being discarded (rule 1.4.2).

**Effect on the work:**
- Stage 1 seeds zero-cost items (P2) and tests them (P3 scenario 12).
- Stage 1 tests the serialized lifecycle and condition variants (P3 scenarios 13 and 14).
- `FINDINGS.md` evaluates the design defaults in 1.6 and the known tensions listed there.
- The gate question (3.7) lists both explicitly.

### 1.6 Inventory design defaults (chosen so the prototype can be built; `FINDINGS.md` must validate each)

These resolve the open design points from the earlier revision. They are defaults, not final: Stage 1 exists to confirm or challenge them, and the user approves the outcome at the gate.

1. **SKU.** `UNIQUE (business_id, sku)` with a distinct SKU per condition variant (for example `ABC-NEW`, `ABC-OB`, `ABC-USED`). This keeps repricing by SKU unambiguous.
2. **Serial number.** Nullable. Unique per business where non-null, through a partial unique index in hand-written migration SQL (Prisma cannot declare it; Stage 2 Alembic must match it). Multiple rows with a null serial number are allowed.
3. **Serialized rows hold at most one unit.** Enforced by `CHECK (serial_number IS NULL OR quantity_on_hand IN (0, 1))`.
4. **Which row a sale line sells from.** The caller names the `inventory_id` for each line. There is no automatic allocation across rows in this phase. Lock ordering (1.4.1.2) is by `inventory_id`.
5. **What `quantity_on_hand` counts.** Sellable units only. A non-sellable serialized unit keeps its row with `quantity_on_hand = 0`.
6. **Returns.** Serialized rows require the assessed `condition`; bulk rows do not accept one (rule 1.4.2).
7. **Cost basis.** A serialized row's `avg_cost_of_goods` holds the unit's exact cost. Weighted-average receiving applies to bulk rows only. Promo and gifted units should be entered as their own serialized rows, because mixing them into a bulk row dilutes the average (one gifted unit plus one unit bought at $10.00 averages to $5.00).

**Known tensions `FINDINGS.md` must evaluate and propose a resolution for (do not resolve silently):**
- `product.price` is a single price shared by every condition variant of a product, so New and Used units snapshot the same `unit_price`. Candidate fix: a per-row list price on `inventory`. This conflicts with the "snapshot `product.price`" decision in 1.5, so it needs the user's approval.
- Damaged returns of bulk (non-serialized) rows are not modeled.
- A unit's condition changes only through returns. Re-grading a damaged unit back to sellable (for example after repair) has no service yet.
- Drift detection: if Prisma's drift check reports the hand-written partial unique index or the CHECK constraints, record that in `FINDINGS.md` as expected and state exactly which objects are excluded from the "no drift" criterion. Do not weaken the check silently.

---

## 2. Repository layout (both stages, side by side)

```
.
├── Plan.md
├── docker-compose.yml           # created in Stage 1, reused in Stage 2
├── docker/init-db.sql           # creates databases: proto, proto_test, app, app_test
├── .gitignore
├── prototype/                   # Stage 1 (kept as the executable reference after Stage 2)
│   ├── package.json
│   ├── tsconfig.json
│   ├── prisma.config.ts
│   ├── .env.example
│   ├── prisma/
│   │   ├── schema.prisma
│   │   └── migrations/
│   ├── generated/prisma/        # gitignored
│   ├── lib/prisma.ts
│   ├── src/errors.ts
│   ├── src/services/            # orders.ts, returns.ts, inventory.ts, metrics.ts
│   ├── scripts/                 # seed.ts, report.ts
│   ├── tests/                   # *.test.ts
│   ├── README.md
│   └── FINDINGS.md              # Stage 1 deliverable and gate document
├── app/                         # Stage 2
├── alembic/                     # Stage 2
├── scripts/                     # Stage 2: mint_dev_token.py, compare_schemas.py
├── tests/                       # Stage 2
├── pyproject.toml               # Stage 2
├── alembic.ini                  # Stage 2
├── Makefile                     # Stage 2
└── README.md                    # Stage 2
```

---

# STAGE 1: Prisma prototype (quick validation only)

## 3.1 Scope

**In scope:** the full v4 physical schema with the serialized inventory shape (1.1 to 1.3) as a Prisma schema and migration, a seed script, service functions that implement business rules 1.4, an automated scenario suite, a margin report, and a findings document.

**Out of scope:** HTTP server, authentication, request validation layers, pagination, Docker image for the app, CI. This is a throwaway-quality harness whose job is to answer: does the schema work, and do the rules hold under real database behavior, including concurrency?

The service functions and tests written here are the **executable specification** that Stage 2 is ported from.

## 3.2 Stack

- Node.js 20 or newer, TypeScript, `tsx` for running TS directly, `node:test` plus `node:assert` for tests (no extra test framework).
- Prisma ORM with the `prisma-client` generator, a `prisma.config.ts` file, and the `@prisma/adapter-pg` driver adapter with `pg`.
- PostgreSQL 16 from the shared `docker-compose.yml`.
- Pin the exact Prisma version that gets installed in `package.json` and record it in `FINDINGS.md`. Prisma's CLI and generator conventions have been changing between major versions. **If any command in this section behaves differently from what is written, follow the current official quickstart for PostgreSQL (https://www.prisma.io/docs/prisma-orm/quickstart/postgresql) and note the difference in `FINDINGS.md`.**

## 3.3 Steps

### P0. Infrastructure (sub-agent `proto-infra`)

**Owns:** `docker-compose.yml`, `docker/init-db.sql`, `.gitignore`, `prototype/package.json`, `prototype/tsconfig.json`, `prototype/prisma.config.ts`, `prototype/.env.example`, `prototype/lib/prisma.ts`.

**Status note:** P0 may already be committed in the repository. Per rule 0.6, verify the existing files against this section and apply only follow-up item 7. Do not recreate them.

1. `docker-compose.yml`: one `postgres:16` service (user `postgres`, password `postgres`, port 5432, named volume) that runs `docker/init-db.sql` on first start. The init script creates four databases: `proto`, `proto_test`, `app`, `app_test`.
2. Create `prototype/`, then inside it:
   ```bash
   npm init -y
   npm install typescript tsx @types/node @types/pg --save-dev
   npm install prisma --save-dev
   npm install @prisma/client @prisma/adapter-pg pg dotenv
   npx prisma init --datasource-provider postgresql --output ../generated/prisma
   ```
   This creates `prisma/schema.prisma`, `prisma.config.ts`, and `.env`.
3. Set `"type": "module"` in `package.json`, configure `tsconfig.json` for ESM and strict mode as the Prisma quickstart describes, and add scripts: `db:generate`, `db:migrate`, `db:migrate:test`, `db:reset`, `db:seed`, `pretest`, `test`, `report`.
4. `.env.example` and `.env`: `DATABASE_URL="postgresql://postgres:postgres@localhost:5432/proto?schema=public"`. Tests use `TEST_DATABASE_URL` pointing at `proto_test`.
5. `lib/prisma.ts` builds a `PrismaClient` with `new PrismaPg({ connectionString })`, reading `DATABASE_URL`, or `TEST_DATABASE_URL` when `NODE_ENV=test`.
6. `.gitignore`: `node_modules`, `.env`, `prototype/generated`, Python caches, `.venv`.
7. **Follow-up: make the test database migratable.** The generated `prisma.config.ts` reads only `DATABASE_URL`, and the `test` script only sets `NODE_ENV=test`, so nothing would ever migrate `proto_test`. Fix both:
   - `prisma.config.ts` selects the datasource URL the same way `lib/prisma.ts` does: `TEST_DATABASE_URL` when `NODE_ENV=test`, otherwise `DATABASE_URL`.
   - Add `"db:migrate:test": "NODE_ENV=test prisma migrate deploy"` and `"pretest": "npm run db:migrate:test"`, so `npm test` always migrates `proto_test` first.
   - Keep `"test": "NODE_ENV=test node --import tsx --test tests/*.test.ts"`.

**Exit check:** `docker compose up -d` succeeds; `psql` can list all four databases; `npx prisma validate` passes on the generated empty schema; after P1 exists, `npm run db:migrate:test` applies the migrations to `proto_test` and leaves `proto` untouched (verify both with `psql`).

### P1. Schema and migration (sub-agent `proto-schema`)

**Owns:** `prototype/prisma/schema.prisma`, `prototype/prisma/migrations/*`.

Model every table in 1.1 and 1.2 following 1.3. Conventions:

- Prisma model and field names are PascalCase and camelCase. **Every** table gets `@@map("snake_case_table")` and **every** column gets `@map("snake_case_column")`, so the physical schema matches the ERD exactly. Enums map to the Postgres enum names in 1.3 with `@@map`.
- Decimals: `@db.Decimal(12, 2)`. Timestamps: `@db.Timestamptz(6)` with `@default(now())`. Use `@updatedAt` on `Inventory.lastUpdated` and `Metric.lastUpdated`. Note that `@updatedAt` only fires through the Prisma Client's normal write methods, so raw SQL writes must set `last_updated` explicitly (rule 1.4.1.4).
- Relations use `onDelete: Restrict`.
- Indexes via `@@index` per 1.3.

The tricky pieces (use as a guide, adapt syntax to the installed Prisma version):

```prisma
enum ItemCondition {
  new
  open_box
  used
  damaged
  doa
  @@map("item_condition")
}

model Product {
  productId  Int  @id @default(autoincrement()) @map("product_id")
  businessId Int  @map("business_id")
  // ...other fields, relations, is_active
  inventory  Inventory[]
  @@unique([productId, businessId])        // target of the composite FK from inventory
  @@map("product")
}

model Inventory {
  inventoryId        Int           @id @default(autoincrement()) @map("inventory_id")
  sku                String
  serialNumber       String?       @map("serial_number")
  condition          ItemCondition @default(new)
  quantityOnHand     Int           @default(0) @map("quantity_on_hand")
  avgCostOfGoods     Decimal       @db.Decimal(12, 2) @map("avg_cost_of_goods")
  msrp               Decimal       @db.Decimal(12, 2)
  currentMarketPrice Decimal       @db.Decimal(12, 2) @map("current_market_price")
  lastUpdated        DateTime      @updatedAt @db.Timestamptz(6) @map("last_updated")
  businessId         Int           @map("business_id")
  productId          Int           @map("product_id")
  business   Business       @relation(fields: [businessId], references: [businessId], onDelete: Restrict)
  product    Product        @relation(fields: [productId, businessId], references: [productId, businessId], onDelete: Restrict)
  orderLines OrderProduct[]
  @@unique([businessId, sku])
  @@unique([inventoryId, productId])       // target of the composite FK from order_product
  @@index([businessId])
  @@index([productId])
  @@index([lastUpdated])
  @@map("inventory")
}
// The partial unique index on (business_id, serial_number) and the serial/quantity CHECK
// cannot be declared in Prisma. They go in the hand-edited migration SQL.

model OrderProduct {
  orderId     Int     @map("order_id")
  inventoryId Int     @map("inventory_id")
  productId   Int     @map("product_id")
  quantity    Int
  unitPrice   Decimal @db.Decimal(12, 2) @map("unit_price")
  unitCogs    Decimal @db.Decimal(12, 2) @map("unit_cogs")
  inventory   Inventory @relation(fields: [inventoryId, productId], references: [inventoryId, productId], onDelete: Restrict)
  returns     Return[]
  @@id([orderId, inventoryId])
  @@index([inventoryId])
  @@index([productId])
  @@map("order_product")
}

model Return {
  // ...returnId, returnDate, reason, businessId, customerId
  orderId           Int           @map("order_id")
  inventoryId       Int           @map("inventory_id")
  quantity          Int
  returnedCondition ItemCondition @map("returned_condition")
  orderProduct OrderProduct @relation(fields: [orderId, inventoryId], references: [orderId, inventoryId], onDelete: Restrict)
  @@map("returns")
}
```

If Prisma rejects a column participating in two relations (`inventory.business_id`, or `order_product.product_id`), keep one relation in the Prisma schema and add the other composite FK in the hand-edited migration SQL instead. Record which approach worked in `FINDINGS.md`.

Prisma's schema language cannot express CHECK constraints or partial indexes. Create the migration in two steps:

```bash
npx prisma migrate dev --name init --create-only
# hand-edit the generated migration.sql to append every CHECK from section 1.3
# and the partial unique index:
#   CREATE UNIQUE INDEX uq_inventory_business_serial
#     ON inventory (business_id, serial_number) WHERE serial_number IS NOT NULL;
npx prisma migrate dev            # applies the edited migration
```

**Exit check:** `npx prisma validate` passes; `npx prisma migrate reset --force` rebuilds the database from scratch with no errors; `npx prisma migrate diff --from-config-datasource --to-schema prisma/schema.prisma --exit-code` (or the equivalent in the installed version) reports no drift, subject to the exclusions rule in 1.6; a quick `psql \d` shows the CHECK constraints, the composite FKs, all three enums, the partial unique index, and all indexes.

### P2. Services and seed (sub-agent `proto-services`)

**Owns:** `prototype/src/**`, `prototype/scripts/**`.

Implement section 1.4 as plain async functions that take a Prisma client or transaction client:

```ts
// src/services/orders.ts
createOrder(db, businessId, { customerId, items: [{ inventoryId, quantity }] }): Promise<OrderWithLines>
// src/services/returns.ts
createReturn(db, businessId, orderId, { inventoryId, quantity, reason, condition? }): Promise<Return>
// src/services/inventory.ts
createInventoryRow(db, businessId, { productId, sku, serialNumber?, condition?, quantityOnHand?, unitCost, msrp, currentMarketPrice }): Promise<Inventory>
receiveStock(db, businessId, inventoryId, { quantity, unitCost }): Promise<Inventory>
setMarketPrice(db, businessId, inventoryId, price): Promise<Inventory>
setMarketPricesBySku(db, businessId, updates: { sku, price }[]): Promise<{ updated: number, unknownSkus: string[] }>
listStale(db, businessId, olderThanHours): Promise<Inventory[]>
// src/services/metrics.ts
recordSaleMetrics(tx, order), recordReturnMetrics(tx, ret)
```

Requirements:
- Wrap each mutating function in `db.$transaction`.
- The stock decrement, the serialized and bulk return updates, and the weighted-average update **must use raw SQL** (`$queryRaw` with parameters) so each is a single atomic statement, per rules 1.4.1.4, 1.4.2, and 1.4.3. Cast enum parameters explicitly (for example `${condition}::item_condition`). The return flow also takes `SELECT ... FOR UPDATE` on the order line (rule 1.4.2.2). Do not read-modify-write through the client.
- `src/errors.ts` defines `NotFoundError`, `InventoryNotInBusinessError`, `InactiveProductError`, `InventoryNotSellableError`, `InsufficientStockError`, `ReturnQuantityExceededError`, `DuplicateItemError`, `ConditionRequiredError`, `ConditionNotApplicableError`, `SerializedInventoryError`.
- `scripts/seed.ts` builds this data through the services where they exist (orders through `createOrder`, inventory through `createInventoryRow`), never by inserting orders directly:
  - 2 platforms, 2 businesses (one per platform), 3 categories, 3 types, 5 customers.
  - 6 products per business. Every product has at least one inventory row (varied stock, cost, MSRP, market price). At least one row has an old `last_updated`.
  - At least two products per business have **several condition variants** (for example `-NEW`, `-OB`, `-USED` SKUs).
  - At least three **serialized** units (with serial numbers) across the businesses, in different conditions.
  - **Zero-cost items:** at least one bulk row with `avg_cost_of_goods = 0.00` (for example a bundled accessory) and at least one serialized promo unit with cost `0.00`.
  - A handful of orders created through `createOrder`, including one that sells a zero-cost item.
- `scripts/report.ts`: prints, per business and product (summed across its inventory rows), units sold, revenue, COGS, margin, margin percent (from order line snapshots only), plus a list of stale inventory rows and a list of non-sellable (`damaged`, `doa`) units on record.

**Exit check:** `npx tsx scripts/seed.ts` then `npx tsx scripts/report.ts` run clean and show plausible numbers, including a zero-cost line whose margin equals its revenue.

### P3. Scenario tests (sub-agent `proto-tests`, a different agent than P2)

**Owns:** `prototype/tests/**`.

Use `node --import tsx --test tests/*.test.ts` against `proto_test`. The `pretest` script (P0 item 7) runs `prisma migrate deploy` against `proto_test` before the suite. Between tests, run `TRUNCATE ... RESTART IDENTITY CASCADE` on all application tables, **never on `_prisma_migrations`**.

Required scenarios (each one must exist and pass, or be recorded as failing in `FINDINGS.md` with the reason):

1. **Order happy path (bulk row):** total equals the sum of line totals; `unit_price` equals the product price at order time; `unit_cogs` equals the inventory average cost at order time; the line carries the correct `inventory_id` and `product_id`; stock decreases by exactly the ordered quantities; `last_updated` advances; one `sales` metric per line.
2. **Snapshots hold:** change `product.price` and `inventory.avg_cost_of_goods` after an order; the order lines and the margin report for that order are unchanged.
3. **Order rejections:** unknown inventory id, another business's inventory row, inactive product, a row in a non-sellable condition, duplicate inventory ids, and insufficient stock each raise the right error, and **leave zero partial rows and unchanged stock**.
4. **Concurrency:**
   - Two simultaneous orders competing for the last unit of one bulk row result in exactly one success, one `InsufficientStockError`, and stock of exactly 0, never negative. Repeat for a serialized unit. Run each 20 times in a loop.
   - Two overlapping multi-item orders in opposite item order complete without deadlock.
   - Two simultaneous returns of the last returnable unit on one order line result in exactly one success and one `ReturnQuantityExceededError`.
5. **Returns (bulk row):** a valid return succeeds and restocks; an inventory row not on the order is rejected; cumulative returns beyond the purchased quantity are rejected; `customer_id` comes from the order; one `returns` metric is written; supplying a `condition` is rejected (`ConditionNotApplicableError`); `returned_condition` equals the row's condition.
6. **Receive stock:** weighted average cost is correct for several sequences (including starting from zero stock); zero total quantity is rejected; receiving onto a serialized row is rejected (`SerializedInventoryError`).
7. **Market price updates:** single update by inventory id and bulk update by SKU both bump `last_updated`; each SKU resolves to exactly one row; unknown SKUs are reported without failing the batch; a SKU belonging to another business is treated as unknown.
8. **Staleness:** `listStale` returns only rows older than the threshold.
9. **Database constraints** (via raw inserts that bypass the services), each must raise an error: every CHECK from 1.3 (including the serial/quantity check); the `returns` composite FK; the `order_product` composite FK (an `inventory_id` paired with a `product_id` it does not belong to is rejected); the `inventory` composite FK (a row whose product belongs to a different business is rejected); unique `customer.email`; unique `(business_id, sku)`; the partial unique serial index (the same serial twice in one business is rejected, the same serial in two different businesses is allowed, and several rows with a null serial are allowed); and `ON DELETE RESTRICT` on a referenced row.
10. **Tenancy:** business B cannot read, sell from, return against, restock, or reprice business A's rows through any service function.
11. **Migration round trip:** `migrate reset` followed by `migrate deploy` succeeds, and the drift check from P1 is still clean (within the 1.6 exclusions rule).
12. **Zero-cost sale:** a sale of the zero-cost bulk row yields `unit_cogs = 0.00`, and the line margin equals the line revenue. Repeat for the zero-cost serialized unit.
13. **Serialized lifecycle:** sell a serialized unit (stock 1 to 0). Return it as `damaged`: the row's condition becomes `damaged`, `quantity_on_hand` stays 0, and a new order for it is rejected (`InventoryNotSellableError`). Create a second unit, sell it, return it as `used`: `quantity_on_hand` returns to 1, the condition is `used`, and it can be sold again. Returning a serialized unit without a `condition` is rejected (`ConditionRequiredError`). `returned_condition` is recorded on each return.
14. **Condition variants:** one product with `-NEW`, `-OB`, and `-USED` rows. Selling from one row does not change the others' stock; each variant keeps its own cost; the report sums them per product; repricing by SKU touches exactly one row.

**Exit check:** `npm test` exits 0, or every failure is documented with its root cause in `FINDINGS.md`.

### P4. Findings and gate document (orchestrator itself, or a fresh `proto-reviewer`)

**Owns:** `prototype/FINDINGS.md`, `prototype/README.md`.

`FINDINGS.md` must contain, in this order:

1. **Environment:** Node, Prisma, and Postgres versions actually used.
2. **Results table:** each scenario from P3 with PASS or FAIL and the command output that proves it.
3. **Schema findings:** anything in the schema that did not work or felt wrong (for example the composite-FK approach, whether Prisma accepted the overlapping relations, the partial unique index and drift detection, `@updatedAt` limitations, rounding in the weighted average, whether `unit_price` should snapshot `current_market_price`). For each, give a concrete **proposed change** to section 1 of this plan.
4. **Rule findings:** any business rule that was ambiguous, contradicted by database behavior, or too slow or lock-heavy, with a proposed fix.
5. **Prisma-specific notes** that do not carry over to SQLAlchemy and Alembic (generated naming, CHECK and partial-index handling, raw SQL needs, enum casts).
6. **Decisions and design defaults:** for each resolved decision in 1.5 and each default in 1.6, whether it held up in the prototype and what, if anything, should change. Include a recommendation on each known tension listed in 1.6, in particular per-condition pricing versus a single `product.price`.
7. **Reusable assets for Stage 2:** the path of the final migration SQL, the seed data, and the test scenarios to port.
8. **Recommendation:** go or no-go for Stage 2, with the list of plan changes needed first.

`README.md` covers how to start the database, migrate, seed, run tests, and run the report.

## 3.7 The gate

After P4, the orchestrator **stops** and sends the user a short report: scenario pass/fail counts, the three most important findings, any proposed ERD or rule changes, and the explicit question "Proceed to Stage 2 (with or without these changes)?" The report must explicitly list (a) the outcome for each design default in 1.6 and (b) the recommendation on per-condition pricing. Do not begin Stage 2 on your own. If the user approves changes, apply them to section 1 of this plan first, then continue.

---

# STAGE 2: Production scaffolding (FastAPI, SQLAlchemy, Alembic)

Start only after the user approves at the gate. Treat `prototype/` as read-only reference material: the TypeScript services in `prototype/src/services/` and the scenarios in `prototype/tests/` are the specification being ported. The Stage 2 schema is the one Stage 1 validated, so there is no separate schema update before Stage 2 unless the gate approves changes.

## 4.1 Stack and decisions

| Topic | Decision |
|---|---|
| Python | 3.12 |
| Web | FastAPI, Pydantic v2, pydantic-settings |
| ORM | SQLAlchemy 2.0 async (`AsyncSession`, `asyncpg`), typed `Mapped[]` style |
| Migrations | Alembic with the async template (`alembic init -t async`) |
| Database | PostgreSQL 16 (`app` and `app_test` from the shared compose file) |
| Auth | HS256 JWT bearer token with a `business_id` claim and optional `is_admin` claim |
| Tenancy | Rule 1.4.8. Cross-tenant access returns 404, never 403. |
| Tooling | ruff (lint + format), pytest, pytest-asyncio, httpx |

If the user later wants sync SQLAlchemy, only `core/db.py`, `deps.py`, the services, and the test fixtures change. Keep that boundary clean.

## 4.2 Target layout

```
app/
├── main.py                 # app factory, router include, exception handlers
├── deps.py                 # get_db, get_current_principal, require_admin, pagination
├── core/
│   ├── config.py           # Settings (pydantic-settings), INVENTORY_STALE_AFTER_HOURS
│   ├── db.py               # engine, async_sessionmaker, Base, naming convention
│   ├── security.py         # JWT decode, Principal dataclass
│   └── errors.py           # domain exceptions + handlers
├── models/                 # one file per entity, enums.py, __init__.py re-exporting all
├── schemas/                # one file per entity + common.py (Page[T])
├── services/               # products, inventory, orders, returns, metrics
└── routers/                # one file per resource + __init__.py (api_router)
alembic/versions/0001_initial_schema.py
scripts/mint_dev_token.py
scripts/compare_schemas.py
tests/
```

## 4.3 Conventions every sub-agent must follow

- Type hints everywhere.
- The SQLAlchemy `Base` uses a constraint naming convention (`pk_`, `fk_`, `uq_`, `ck_`, `ix_`) so migrations are deterministic.
- Models use `Mapped[...]` and `mapped_column`. Relationships use `back_populates` and `lazy="raise"` by default; services load what they need with `selectinload`.
- `last_updated` columns: `server_default=func.now()` and `onupdate=func.now()`, and raw or Core `UPDATE` statements set it explicitly.
- Pydantic schemas per entity: `XBase`, `XCreate`, `XUpdate` (all optional, for PATCH), `XRead` (`from_attributes=True`). Clients never send primary keys, `business_id`, `total_amount`, `unit_price`, or `unit_cogs`.
- Routers contain no business logic and no SQL beyond trivial reads. They call services and map results to schemas.
- Pagination: `limit` (1 to 200, default 50) and `offset` (>= 0). List endpoints return `Page[T]` = `{items, total, limit, offset}`.
- Error body shape: `{"detail": str, "code": str}`.
- No secrets in code. All configuration comes from environment variables through `Settings`.
- Run `ruff check` and `ruff format` before reporting a phase complete.

## 4.4 Phases

### S0. Foundation (sub-agent `foundation`)

**Owns:** `pyproject.toml`, `Makefile`, `.env.example`, `README.md` (skeleton), `app/main.py`, `app/deps.py`, everything in `app/core/`, `scripts/mint_dev_token.py`.

1. `pyproject.toml` dependencies: `fastapi`, `uvicorn[standard]`, `sqlalchemy[asyncio]>=2.0`, `asyncpg`, `alembic`, `pydantic>=2`, `pydantic-settings`, `pyjwt`; dev: `pytest`, `pytest-asyncio`, `httpx`, `ruff`, `psycopg[binary]` (for `compare_schemas.py`).
2. `core/config.py`: `DATABASE_URL` (default database `app`), `TEST_DATABASE_URL` (`app_test`), `JWT_SECRET`, `JWT_ALGORITHM="HS256"`, `INVENTORY_STALE_AFTER_HOURS=24`.
3. `core/db.py`, `core/security.py` (invalid or missing token gives 401).
4. `core/errors.py`: exceptions `NotFoundError`, `ConflictError`, `DomainValidationError`, with subclasses `InventoryNotInBusinessError`, `InactiveProductError`, `InventoryNotSellableError`, `ReturnQuantityExceededError`, `DuplicateItemError`, `ConditionRequiredError`, `ConditionNotApplicableError`, `SerializedInventoryError` (all 422), and `InsufficientStockError` (409). Handlers: NotFound to 404, Conflict and `IntegrityError` to 409, DomainValidation to 422.
5. `deps.py`: `get_db` (commit on success, rollback on exception), `get_current_principal`, `require_admin`, `Pagination`.
6. `main.py`: app factory, `/health`, handler registration, include `app.routers.api_router` under `/api/v1` (guard the import so S0 runs before routers exist).

**Exit check:** `uvicorn app.main:app` starts and `/health` returns 200.

### S1. Models and migration (sub-agent `models`)

**Owns:** `app/models/*`, `alembic.ini`, `alembic/*`.

1. One model file per entity matching 1.1, 1.2, and 1.3 exactly, including:
   - the `inventory` composite FK to `product` and the `product (product_id, business_id)` unique constraint;
   - the `inventory (inventory_id, product_id)` unique constraint and the `order_product` composite FK to it;
   - the `returns (order_id, inventory_id)` composite FK to `order_product`;
   - the partial unique index on `inventory (business_id, serial_number)` (use `Index(..., unique=True, postgresql_where=...)`);
   - the `item_condition`, `sender_type`, and `metric_type` enums;
   - `order_product.unit_cogs`, all CHECKs (including the serial/quantity check), indexes, and `ON DELETE RESTRICT`.
2. Tables: `sales_platform`, `business`, `customer`, `category`, `product_type`, `product`, `inventory`, `orders`, `order_product`, `returns`, `metrics`, `messages`.
3. Initialize Alembic with `-t async`; `env.py` reads `DATABASE_URL` from `Settings`, sets `target_metadata = Base.metadata`, and enables `compare_type=True`.
4. Generate `0001_initial_schema.py` with `alembic revision --autogenerate`, then **hand-review it**: enums created and dropped correctly, composite FKs, CHECKs, and the partial unique index present, constraint names match the convention.
5. Use `prototype/prisma/migrations/*/migration.sql` as a cross-reference for what the final physical schema should contain.

**Exit check:** on an empty database, `alembic upgrade head`, `alembic downgrade base`, and `alembic upgrade head` all succeed, and `alembic check` reports no drift.

### S2. Schemas and services (two sub-agents in parallel: `schemas`, `services`)

Both depend only on S1 and on the contracts below.

#### `schemas` sub-agent (owns `app/schemas/*`)

- `common.py`: generic `Page[T]` and `ErrorResponse`.
- Per entity: `<Entity>Create`, `<Entity>Update`, `<Entity>Read`.
- Special cases:
  - `OrderCreate = {customer_id, items: list[OrderItemCreate]}`, `OrderItemCreate = {inventory_id, quantity (gt 0)}`; at least one item; reject duplicate `inventory_id`s. `OrderRead` includes `items` with `inventory_id`, `product_id`, `quantity`, `unit_price`, `unit_cogs`, and computed `line_total`, `line_cogs`, `line_margin`. No `OrderUpdate`.
  - `ReturnCreate = {inventory_id, quantity (gt 0), reason, condition: ItemCondition | None}`; `order_id` comes from the URL. `ReturnRead` includes `returned_condition`.
  - `InventoryCreate = {product_id, sku, serial_number: str | None, condition (default new), quantity_on_hand >= 0, avg_cost_of_goods >= 0, msrp >= 0, current_market_price >= 0}`. If `serial_number` is set, `quantity_on_hand` must be 0 or 1. `InventoryUpdate` allows only `sku` and `msrp`. `InventoryRead` adds computed booleans `is_stale`, `is_serialized`, and `is_sellable`. Schemas `ReceiveStock = {quantity (gt 0), unit_cost (>= 0)}`, `MarketPriceUpdate = {current_market_price (>= 0)}`, `MarketPriceBulkItem = {sku, current_market_price}`, and `MarketPriceBulkResult = {updated, unknown_skus}`.
  - `MetricRead` only. `MessageCreate = {customer_id, content, sender_type}`.
  - `ProductCreate` and `ProductUpdate` validate `price >= 0` with two decimal places.

#### `services` sub-agent (owns `app/services/*`)

Contract (signatures are fixed so routers can be written in parallel):

```python
# services/products.py
async def list_products(db, business_id, *, category_id=None, type_id=None, is_active=None, q=None, page) -> tuple[list[Product], int]
async def create_product(db, business_id, data: ProductCreate) -> Product
async def update_product(db, business_id, product_id, data: ProductUpdate) -> Product
async def deactivate_product(db, business_id, product_id) -> None

# services/inventory.py
async def list_inventory(db, business_id, *, product_id=None, condition=None, serialized: bool | None = None, sellable: bool | None = None, stale: bool | None = None, sku=None, page) -> tuple[list[Inventory], int]
async def get_inventory(db, business_id, inventory_id) -> Inventory
async def create_inventory(db, business_id, data: InventoryCreate) -> Inventory
async def update_inventory(db, business_id, inventory_id, data: InventoryUpdate) -> Inventory
async def set_market_price(db, business_id, inventory_id, price) -> Inventory
async def set_market_prices_by_sku(db, business_id, updates) -> MarketPriceBulkResult
async def receive_stock(db, business_id, inventory_id, data: ReceiveStock) -> Inventory

# services/orders.py
async def create_order(db, business_id, data: OrderCreate) -> Order
async def get_order(db, business_id, order_id) -> Order
async def list_orders(db, business_id, *, customer_id=None, date_from=None, date_to=None, page) -> tuple[list[Order], int]

# services/returns.py
async def create_return(db, business_id, order_id, data: ReturnCreate) -> Return
async def get_return(db, business_id, return_id) -> Return
async def list_returns(db, business_id, *, order_id=None, customer_id=None, page) -> tuple[list[Return], int]

# services/metrics.py
async def record_sale_metrics(db, order: Order) -> None
async def record_return_metrics(db, ret: Return) -> None
async def list_metrics(db, business_id, *, metric_type=None, product_id=None, order_id=None, date_from=None, date_to=None, page) -> tuple[list[Metric], int]
```

Implement exactly the business rules in 1.4. Port each function from its TypeScript counterpart in `prototype/src/services/`. In particular, stock decrement, the serialized and bulk return updates, and weighted-average receive each use one SQLAlchemy Core `UPDATE ... RETURNING` statement, never read-modify-write through ORM objects, and the return flow locks the order line with `SELECT ... FOR UPDATE`.

**Exit check (both):** modules import cleanly and `ruff` passes. Behavior is verified in S4.

### S3. Routers (three sub-agents in parallel: `routers_a`, `routers_b`, `routers_c`)

All routes live under `/api/v1`. Every route except `/health` requires a valid bearer token. Router rules: declare `response_model` on every route, set explicit status codes, add `tags` and `summary`, and take `business_id` only from `Principal`, never from the body, path, or query string.

#### `routers_a`: reference data, businesses, products, customers

**Owns:** `platforms.py`, `categories.py`, `product_types.py`, `businesses.py`, `products.py`, `customers.py` in `app/routers/`.

| Resource | Endpoints | Rules |
|---|---|---|
| Sales platforms, categories, product types | `GET /`, `GET /{id}`, `POST /`, `PATCH /{id}`, `DELETE /{id}` | Reads for any authenticated business; writes require `is_admin`; deleting a referenced row returns 409 |
| Businesses | `GET /businesses/me`, `PATCH /businesses/me`, `GET /businesses` (admin), `POST /businesses` (admin) | `/me` resolves from the token |
| Products | `GET /products`, `POST /products`, `GET /products/{id}`, `PATCH /products/{id}`, `DELETE /products/{id}` | `DELETE` deactivates. Filters: `category_id`, `type_id`, `is_active`, `q`. |
| Customers | `GET /customers`, `POST /customers`, `GET /customers/{id}`, `PATCH /customers/{id}` | Customers are global. A business sees only customers that have an order, return, or message with it, plus ones it just created. Duplicate email returns 409. |

#### `routers_b`: transactions

**Owns:** `orders.py`, `returns.py`, `messages.py`, `metrics.py`, and `app/routers/__init__.py` (builds `api_router` including all routers from A, B, and C).

| Resource | Endpoints | Rules |
|---|---|---|
| Orders | `POST /orders` (201), `GET /orders`, `GET /orders/{id}` | No update or delete. Items name an `inventory_id`. Filters: `customer_id`, `date_from`, `date_to`. |
| Returns | `POST /orders/{order_id}/returns` (201), `GET /returns`, `GET /returns/{id}` | Body names an `inventory_id` and, for serialized units, a `condition`. Filters: `order_id`, `customer_id`. |
| Messages | `POST /messages` (201), `GET /messages` | Append-only. Filters: `customer_id`, `sender_type`, `date_from`, `date_to`. |
| Metrics | `GET /metrics` | Read-only |

#### `routers_c`: inventory

**Owns:** `app/routers/inventory.py`.

| Endpoint | Behavior |
|---|---|
| `GET /inventory` | Paginated. Filters: `product_id`, `condition`, `serialized` (bool), `sellable` (bool), `stale` (bool), `sku`. |
| `POST /inventory` (201) | Create an inventory row (bulk or serialized) for one of the business's products. 409 if the SKU is taken or the serial number is already used in this business. |
| `GET /inventory/{inventory_id}` | One row, with `is_stale`, `is_serialized`, `is_sellable` |
| `PATCH /inventory/{inventory_id}` | `sku` and `msrp` only. Quantity, average cost, serial number, and condition cannot be patched. |
| `PUT /inventory/{inventory_id}/market-price` | Frequent single price update. Bumps `last_updated`. |
| `PUT /inventory/market-prices` | Bulk update by SKU. Returns `{updated, unknown_skus}`. Unknown SKUs do not fail the batch. |
| `POST /inventory/{inventory_id}/receive` | Receive stock and recompute weighted average cost (rule 1.4.3). 422 on a serialized row. |

Declare the static path `/inventory/market-prices` before the parameterized `/{inventory_id}` routes so it is not shadowed.

**Exit check:** `/docs` renders every route and the app starts with no import errors.

### S4. Tests (sub-agent `tests`, a different agent than the ones that wrote services and routers)

**Owns:** `tests/*`.

Fixtures (`conftest.py`):
- Session-scoped engine on `TEST_DATABASE_URL`; run `alembic upgrade head` once per session.
- Function-scoped session bound to a connection with an outer transaction and `join_transaction_mode="create_savepoint"`, rolled back after each test. Concurrency tests are the exception: they use separate committed sessions and truncate afterwards.
- `get_db` overridden to the test session; `httpx.AsyncClient` with `ASGITransport`.
- Token helpers for business A, business B, and an admin. Factory helpers for platforms, businesses, categories, types, products, inventory (bulk and serialized), customers.

Required tests. **Port every scenario from `prototype/tests/` (all P3 scenarios), expressed at the HTTP level where applicable, plus:**

1. **Auth:** missing or invalid token gives 401; a non-admin writing reference data gives 403.
2. **Tenancy:** business B gets 404 for business A's product, inventory row, order, return, and metrics, and list endpoints never include A's rows. Business B's bulk market-price update ignores A's SKUs.
3. **Order creation over HTTP:** client-supplied `unit_price`, `unit_cogs`, or `total_amount` is ignored or rejected; response includes line margin fields; insufficient stock returns 409 with code and leaves stock unchanged.
4. **Concurrency over HTTP:** two simultaneous order requests for the last unit give one 201 and one 409; two simultaneous returns of the last returnable unit give one 201 and one 422.
5. **Inventory API:** create bulk and serialized rows, duplicate-SKU 409, duplicate-serial 409 within a business (and allowed across businesses), PATCH cannot change quantity, average cost, serial number, or condition, the `stale`, `serialized`, `sellable`, and `condition` filters work, `is_stale` follows `INVENTORY_STALE_AFTER_HOURS`, receiving onto a serialized row gives 422, and the bulk route is not shadowed by `/{inventory_id}`.
6. **Products:** `DELETE` deactivates; the product stays readable and referenced by old orders; new orders cannot include its inventory rows; returns against old orders still work.
7. **Metrics:** read-only (POST gives 405).
8. **Pagination:** `limit`, `offset`, `total` behave; `limit=500` gives 422.
9. **Migration:** `upgrade head`, `downgrade base`, `upgrade head` round-trips; `alembic check` is clean.

**Exit check:** `pytest -q` is fully green.

### S5. Review and hand-off (orchestrator itself, or a fresh `reviewer` that has not seen the earlier work)

1. Run the full verification list in section 5.
2. **Schema equivalence check.** Write `scripts/compare_schemas.py`, which connects to the `proto` database (Prisma-migrated) and the `app` database (Alembic-migrated) and compares them **structurally, ignoring object names**: tables, columns (type, nullability, numeric precision and scale, defaults), primary keys, foreign keys (columns, target, `ON DELETE`), unique constraints and indexes (by column set and, for partial indexes, by predicate), CHECK constraints (by column and normalized expression), and enum values. Ignore `_prisma_migrations` and `alembic_version`. The script exits non-zero on any difference. Every unavoidable difference must be listed with its reason in the final report rather than suppressed.
3. Cross-check: every table in 1.1 has a model; every model is in the migration; every ERD relationship exists as an FK (the `PRODUCT` to `ORDER_PRODUCT` relationship is enforced through the composite FK to `inventory`, as documented in 1.1); every endpoint in S3 exists in `/openapi.json`; every change in 1.2 is documented in `README.md`.
4. Finish `README.md`: setup, `make` targets, how to mint a dev token, how to run migrations and tests, endpoint overview, the deviations list, the resolved decisions and inventory design defaults (1.5 and 1.6) with what the prototype showed, and a short "how the prototype relates to the app" note.
5. Final report to the user: what was built, what was verified (with command output), anything that diverged from this plan and why, and the open questions that still need an answer.

---

## 5. Definition of done

**Stage 1 (run from `prototype/`, with the database up):**

```bash
docker compose up -d
npm install
npx prisma validate
npx prisma migrate reset --force
npm run db:generate
npm run db:seed
npm test          # runs pretest first, which migrates proto_test
npm run report
```

Acceptance: all commands exit 0 (or each failure is root-caused in `FINDINGS.md`); no float is used for money; every FK is indexed; every CHECK constraint and the partial unique index exist in the database; the concurrency scenarios pass 20 consecutive runs; a serialized unit never holds more than one unit of stock; a returned unit in a non-sellable condition never counts as sellable stock; a zero-cost sale yields a margin equal to its revenue; `FINDINGS.md` is complete; the orchestrator has stopped at the gate.

**Stage 2 (run from the repository root, after approval):**

```bash
docker compose up -d
cp .env.example .env
pip install -e ".[dev]"
alembic upgrade head
alembic check
alembic downgrade base && alembic upgrade head
ruff check . && ruff format --check .
pytest -q
python scripts/compare_schemas.py
uvicorn app.main:app &
curl -s localhost:8000/health
curl -s localhost:8000/openapi.json | python -c "import sys,json; print(len(json.load(sys.stdin)['paths']))"
```

Acceptance: all commands succeed; no route accepts `business_id` from the client; no float is used for money; every FK is indexed; orders and metrics cannot be modified or deleted through the API; stock never goes negative under concurrent orders; historical margins never change when inventory cost or price changes; the same serialized-unit and non-sellable-return guarantees as Stage 1 hold over HTTP.

## 6. Out of scope for both stages

Background workers, caching, rate limiting, user and password management (tokens come from a dev script), a Docker image for the API, CI configuration, soft-delete for entities other than products, purchase orders and supplier modeling, multi-warehouse inventory, inventory adjustment history or audit log, automated price feeds, automatic allocation of one order line across several inventory rows (the caller names the row), damaged returns of bulk rows, re-grading a unit's condition outside of returns, and per-condition list pricing (pending the `FINDINGS.md` recommendation). List any of these the user wants next in the final report.
