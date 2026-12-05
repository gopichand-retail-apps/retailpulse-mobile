import { randomUUID } from "node:crypto"
import { audit, type Clock } from "../audit.ts"
import { bootstrapInput, parseInput } from "../contracts.ts"
import { type Database, one, run, transact } from "../db.ts"
import { allow } from "../failure.ts"
import { hashPassword } from "./credentials.ts"

/**
 * Single-use first-owner enrollment for an empty local reporting instance. It runs only from the local
 * operator tool, never over HTTP, and closes permanently once a business exists.
 */
export async function bootstrapOwner(db: Database, raw: unknown, now: Clock) {
  const input = parseInput(bootstrapInput, raw)
  allow(!(await one(db, "SELECT 1 FROM business LIMIT 1")), 409, "BOOTSTRAP_CLOSED")
  const passwordHash = await hashPassword(input.password)
  const ids = { businessId: randomUUID(), ownerId: randomUUID(), locationId: randomUUID(), sourceId: randomUUID() }
  const at = now().toISOString()
  await transact(db, async () => {
    allow(!(await one(db, "SELECT 1 FROM business LIMIT 1")), 409, "BOOTSTRAP_CLOSED")
    await run(
      db,
      "INSERT INTO business (id, name, created_at) VALUES (?,?,?)",
      ids.businessId,
      input.businessName,
      at,
    )
    await run(
      db,
      "INSERT INTO location (id, business_id, code, name, time_zone, currency, created_at) VALUES (?,?,?,?,?,?,?)",
      ids.locationId,
      ids.businessId,
      input.location.code,
      input.location.name,
      input.location.timeZone,
      input.location.currency,
      at,
    )
    await run(
      db,
      `INSERT INTO person (id, business_id, login, display_name, role, password_hash, created_at)
       VALUES (?,?,?,?,'owner',?,?)`,
      ids.ownerId,
      ids.businessId,
      input.ownerLogin,
      input.ownerName,
      passwordHash,
      at,
    )
    await run(
      db,
      "INSERT INTO data_source (id, business_id, kind, name, created_at) VALUES (?,?,'sales_export_v1',?,?)",
      ids.sourceId,
      ids.businessId,
      input.sourceName,
      at,
    )
    await audit(
      db,
      { businessId: ids.businessId, actorId: ids.ownerId, action: "bootstrap", target: null, result: "ok" },
      now,
    )
  })
  return ids
}
