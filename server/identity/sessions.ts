import { audit, type Clock } from "../audit.ts"
import { type Database, one, run } from "../db.ts"
import { allow, Failure } from "../failure.ts"
import { digest, newToken, verifyPassword } from "./credentials.ts"

export type Role = "owner" | "location_manager" | "restricted_viewer"
export type Principal = { personId: string; businessId: string; role: Role; sessionDigest: string }

/** Absolute lifetime and idle limit for bearer sessions; both are enforced on every request. */
export const sessionPolicy = { absoluteMs: 12 * 60 * 60 * 1000, idleMs: 60 * 60 * 1000 }

export async function signIn(db: Database, input: { login: string; password: string }, now: Clock) {
  const login = input.login.trim().toLowerCase()
  const person = await one<{ id: string; business_id: string; password_hash: string }>(
    db,
    "SELECT id, business_id, password_hash FROM person WHERE login = ? AND disabled_at IS NULL",
    login,
  )
  const verified = await verifyPassword(input.password, person?.password_hash)
  if (!verified || !person) {
    await audit(
      db,
      { businessId: null, actorId: null, action: "session.create", target: null, result: "denied" },
      now,
    )
    throw new Failure(401, "INVALID_CREDENTIALS")
  }
  const token = newToken()
  const at = now()
  const expiresAt = new Date(at.getTime() + sessionPolicy.absoluteMs).toISOString()
  await run(
    db,
    "INSERT INTO session (digest, person_id, created_at, expires_at, last_seen_at) VALUES (?,?,?,?,?)",
    digest(token),
    person.id,
    at.toISOString(),
    expiresAt,
    at.toISOString(),
  )
  await audit(
    db,
    { businessId: person.business_id, actorId: person.id, action: "session.create", target: null, result: "ok" },
    now,
  )
  return { token, expiresAt }
}

export async function authenticate(
  db: Database,
  authorization: string | undefined,
  now: Clock,
): Promise<Principal> {
  const token = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(authorization ?? "")?.[1]
  if (!token) throw new Failure(401, "UNAUTHENTICATED")
  const at = now()
  const sessionDigest = digest(token)
  const found = await one<{ person_id: string; business_id: string; role: Role }>(
    db,
    `SELECT s.person_id, p.business_id, p.role FROM session s JOIN person p ON p.id = s.person_id
     WHERE s.digest = ? AND p.disabled_at IS NULL AND s.expires_at > ? AND s.last_seen_at > ?`,
    sessionDigest,
    at.toISOString(),
    new Date(at.getTime() - sessionPolicy.idleMs).toISOString(),
  )
  allow(found, 401, "UNAUTHENTICATED")
  await run(db, "UPDATE session SET last_seen_at = ? WHERE digest = ?", at.toISOString(), sessionDigest)
  return { personId: found.person_id, businessId: found.business_id, role: found.role, sessionDigest }
}

export async function signOut(db: Database, principal: Principal, now: Clock) {
  await run(db, "DELETE FROM session WHERE digest = ?", principal.sessionDigest)
  await audit(
    db,
    {
      businessId: principal.businessId,
      actorId: principal.personId,
      action: "session.delete",
      target: null,
      result: "ok",
    },
    now,
  )
}
