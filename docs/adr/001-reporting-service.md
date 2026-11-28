# ADR 001: A separate loopback reporting service for the mobile client

**Status:** accepted for slice RP-A, 2026-11-28 · **Owner approval of the V3 design:** 2026-11-24.

## Context

The specification proposes reusing APP-07's Node ESM reporting module behind authentication, with one authorized
source and a local SQLite projection. The owner's instruction for this task forbids changes to the existing ten
retail apps. APP-07 has no employee authorization. Its UTC day windows and zero-baseline percentages do not meet
the business-local, coverage-aware metric rules. P0 requires a second scoped session, so role and location scope
need server enforcement.

## Decision

Build a small modular monolith in `server/` of this repository:

- Node 24.15 ESM, TypeScript with native type stripping
- built-in `node:sqlite` in WAL mode, with this process as the one coordinated writer
- zod for input shapes
- three modules: identity, ingest, reporting

It binds only 127.0.0.1, accepts only owner-imported `sales_export.v1` files, and never writes to any other domain.

## Alternatives

| Option | Why not now |
| --- | --- |
| Modify APP-07 | Forbidden by the owner. Would also need separate cross-repo authorization. |
| On-device-only book | Cannot enforce manager/viewer scope or provide the second scoped session P0 requires. |
| PostgreSQL | No measured concurrency need. Adds a service. The spec keeps SQLite until measurement demands otherwise. |

## Consequences and exit path

- **Process-local limits.** Rate limits and the single writer are process-local; this is not multi-instance safe.
- **No exposure yet.** No HTTPS deployment exists, so devices outside the development mapping cannot connect.
- **Exit to a shared platform service:**
  1. Export batches and facts with their `file_sha256` and revisions.
  2. Preview the ID mapping.
  3. Reconcile per-currency counts and totals.
  4. Freeze imports here.
  5. Prove reads from the new service.
  6. Switch the client's `RP_API_BASE`.
