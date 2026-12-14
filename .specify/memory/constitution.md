# ecomm-db Constitution

## Core Principles

### I. Money Is Exact
All monetary values are `NUMERIC` (Decimal(12,2) in Prisma, `Numeric` in SQLAlchemy). Floats are never used for money anywhere, including intermediate calculations and tests.

### II. Atomic Stock Changes
Stock decrement, restock, and weighted-average cost updates are each a single atomic SQL statement (`UPDATE ... RETURNING`). Never read-modify-write through ORM objects. Multi-row locks are taken in ascending key order to prevent deadlocks.

### III. Tenancy On Every Query
Every query on a business-owned table is filtered by the acting business. Looking up another business's row behaves exactly like a missing row (404, not 403).

### IV. Snapshot At Sale
Order lines snapshot `unit_price` and `unit_cogs` at the time of sale. Margins and history are computed from snapshots only, never from live inventory or product prices.

### V. Prototype Before Production
Stage 1 (Prisma prototype) must pass and be reviewed at the gate before Stage 2 (FastAPI) starts. Schema problems found in Stage 1 are proposals in `prototype/FINDINGS.md`; the ERD is not changed without user approval.

### VI. Tests Prove The Rules
Every business rule has a test that exercises it against a real PostgreSQL database, including concurrency. Reported results must come from real command output, never assumed.

## Additional Constraints

- Stack: PostgreSQL 16; Stage 1 TypeScript/Node/Prisma (exact versions pinned); Stage 2 FastAPI, SQLAlchemy, Alembic.
- Stage 2 requires the pre-Stage 2 schema update in Plan section 1.5 (serialized 1:many inventory with serial number and condition, and return condition tracking).
- Secrets and `.env` files are never committed.

## Development Workflow

- Commits follow Conventional Commits (https://www.conventionalcommits.org/en/v1.0.0-beta/#specification).
- Sub-agents edit only files they own; contract mismatches are reported, never silently diverged from.
- Formatter and linter run before a phase is declared done.
- Work stops at the Stage 1 gate and waits for explicit user approval.

## Governance

This constitution supersedes other practices. Amendments require user approval and a note in the commit message. Plan section 1.5 holds the resolved product decisions.

**Version**: 1.0.0 | **Ratified**: 2026-12-13 | **Last Amended**: 2026-12-13
