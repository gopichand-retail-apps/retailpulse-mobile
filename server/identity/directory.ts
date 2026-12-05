import { randomUUID } from "node:crypto"
import { audit, type Clock } from "../audit.ts"
import { locationInput, memberInput, parseInput } from "../contracts.ts"
import { type Database, isUniqueViolation, many, one, run, transact } from "../db.ts"
import { allow, Failure } from "../failure.ts"
import { readableLocations, requireRole } from "./access.ts"
import { hashPassword } from "./credentials.ts"
import type { Principal } from "./sessions.ts"

async function actorAudit(db: Database, actor: Principal, action: string, target: string, now: Clock) {
  await audit(db, { businessId: actor.businessId, actorId: actor.personId, action, target, result: "ok" }, now)
}

export async function addLocation(db: Database, actor: Principal, raw: unknown, now: Clock) {
  requireRole(actor, "owner")
  const input = parseInput(locationInput, raw)
  const id = randomUUID()
  try {
    await transact(db, async () => {
      await run(
        db,
        "INSERT INTO location (id, business_id, code, name, time_zone, currency, created_at) VALUES (?,?,?,?,?,?,?)",
        id,
        actor.businessId,
        input.code,
        input.name,
        input.timeZone,
        input.currency,
        now().toISOString(),
      )
      await actorAudit(db, actor, "location.create", id, now)
    })
  } catch (error) {
    if (isUniqueViolation(error)) throw new Failure(409, "LOCATION_CODE_TAKEN")
    throw error
  }
  return { id }
}

export async function addMember(db: Database, actor: Principal, raw: unknown, now: Clock) {
  requireRole(actor, "owner")
  const input = parseInput(memberInput, raw)
  const passwordHash = await hashPassword(input.password)
  const id = randomUUID()
  const at = now().toISOString()
  try {
    await transact(db, async () => {
      for (const locationId of new Set(input.locationIds)) {
        const owned = await one(
          db,
          "SELECT 1 FROM location WHERE id = ? AND business_id = ?",
          locationId,
          actor.businessId,
        )
        allow(owned, 404, "LOCATION_UNAVAILABLE")
      }
      await run(
        db,
        `INSERT INTO person (id, business_id, login, display_name, role, password_hash, created_at)
         VALUES (?,?,?,?,?,?,?)`,
        id,
        actor.businessId,
        input.login,
        input.displayName,
        input.role,
        passwordHash,
        at,
      )
      for (const locationId of new Set(input.locationIds)) {
        await run(
          db,
          "INSERT INTO location_grant (person_id, location_id, granted_at) VALUES (?,?,?)",
          id,
          locationId,
          at,
        )
      }
      await actorAudit(db, actor, "member.create", id, now)
    })
  } catch (error) {
    if (isUniqueViolation(error)) throw new Failure(409, "LOGIN_TAKEN")
    throw error
  }
  return { id }
}

export async function revokeGrant(
  db: Database,
  actor: Principal,
  personId: string,
  locationId: string,
  now: Clock,
) {
  requireRole(actor, "owner")
  await transact(db, async () => {
    const result = await run(
      db,
      `UPDATE location_grant SET revoked_at = ?
       WHERE person_id = ? AND location_id = ? AND revoked_at IS NULL
       AND person_id IN (SELECT id FROM person WHERE business_id = ?)`,
      now().toISOString(),
      personId,
      locationId,
      actor.businessId,
    )
    allow(result.changes === 1, 404, "GRANT_UNAVAILABLE")
    await actorAudit(db, actor, "grant.revoke", `${personId}:${locationId}`, now)
  })
}

/** What the signed-in person may see and do. Capabilities are hints for UI; the server enforces each one. */
export async function describeScope(db: Database, principal: Principal) {
  const person = await one<{ display_name: string; business_name: string }>(
    db,
    "SELECT p.display_name, b.name AS business_name FROM person p JOIN business b ON b.id = p.business_id WHERE p.id = ?",
    principal.personId,
  )
  allow(person, 401, "UNAUTHENTICATED")
  const locations = await Promise.all(
    (await readableLocations(db, principal)).map(async (location) => {
      const coverage = await one<{ from_date: string | null; to_date: string | null; last_ingest: string | null }>(
        db,
        `SELECT min(coverage_from) AS from_date, max(coverage_to_exclusive) AS to_date, max(committed_at) AS last_ingest
       FROM import_batch WHERE location_id = ?`,
        location.id,
      )
      return {
        id: location.id,
        code: location.code,
        name: location.name,
        timeZone: location.time_zone,
        currency: location.currency,
        coverage: coverage?.from_date
          ? { from: coverage.from_date, toExclusive: coverage.to_date, lastIngestAt: coverage.last_ingest }
          : null,
      }
    }),
  )
  const owner = principal.role === "owner"
  const sources = owner
    ? await many<{ id: string; kind: string; name: string }>(
        db,
        "SELECT id, kind, name FROM data_source WHERE business_id = ? ORDER BY name LIMIT 50",
        principal.businessId,
      )
    : []
  return {
    person: { id: principal.personId, displayName: person.display_name, role: principal.role },
    business: { id: principal.businessId, name: person.business_name },
    locations,
    sources,
    capabilities: { import: owner, detail: principal.role !== "restricted_viewer" },
  }
}
