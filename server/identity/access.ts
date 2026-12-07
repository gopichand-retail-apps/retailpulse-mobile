import { type Database, many, one } from "../db.ts"
import { allow, Failure } from "../failure.ts"
import type { Principal, Role } from "./sessions.ts"

export type LocationRow = { id: string; code: string; name: string; time_zone: string; currency: string }

export function requireRole(principal: Principal, ...roles: Role[]) {
  if (!roles.includes(principal.role)) throw new Failure(403, "ROLE_FORBIDDEN")
}

/**
 * Owners read every location of their business; other roles read only active grants. A location that
 * does not exist and one the caller may not read produce the same response, so IDs cannot be probed.
 */
export async function readableLocation(
  db: Database,
  principal: Principal,
  locationId: string,
): Promise<LocationRow> {
  const row =
    principal.role === "owner"
      ? await one<LocationRow>(
          db,
          "SELECT id, code, name, time_zone, currency FROM location WHERE id = ? AND business_id = ?",
          locationId,
          principal.businessId,
        )
      : await one<LocationRow>(
          db,
          `SELECT l.id, l.code, l.name, l.time_zone, l.currency FROM location l
           JOIN location_grant g ON g.location_id = l.id
           WHERE l.id = ? AND l.business_id = ? AND g.person_id = ? AND g.revoked_at IS NULL`,
          locationId,
          principal.businessId,
          principal.personId,
        )
  allow(row, 404, "LOCATION_UNAVAILABLE")
  return row
}

export async function readableLocations(db: Database, principal: Principal): Promise<LocationRow[]> {
  return principal.role === "owner"
    ? await many<LocationRow>(
        db,
        "SELECT id, code, name, time_zone, currency FROM location WHERE business_id = ? ORDER BY code LIMIT 200",
        principal.businessId,
      )
    : await many<LocationRow>(
        db,
        `SELECT l.id, l.code, l.name, l.time_zone, l.currency FROM location l
         JOIN location_grant g ON g.location_id = l.id
         WHERE l.business_id = ? AND g.person_id = ? AND g.revoked_at IS NULL ORDER BY l.code LIMIT 200`,
        principal.businessId,
        principal.personId,
      )
}
