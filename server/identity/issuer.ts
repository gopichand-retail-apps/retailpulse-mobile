import { createRemoteJWKSet, type JWTVerifyGetKey, jwtVerify } from "jose"
import type { Clock } from "../audit.ts"
import { type Database, one, run } from "../db.ts"
import { allow, Failure } from "../failure.ts"
import type { Principal, Role } from "./sessions.ts"

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i

export function issuerVerifier(
  issuer: string,
  keys: JWTVerifyGetKey = createRemoteJWKSet(new URL(`${issuer}/.well-known/jwks.json`), {
    timeoutDuration: 3000,
  }),
) {
  return async function verify(authorization: string | undefined, now: Clock) {
    const token = /^Bearer ([A-Za-z0-9_.-]{1,8192})$/.exec(authorization ?? "")?.[1]
    allow(token, 401, "UNAUTHENTICATED")
    try {
      const { payload } = await jwtVerify(token, keys, {
        issuer,
        audience: "authenticated",
        algorithms: ["ES256", "RS256"],
        requiredClaims: ["sub", "exp", "iat", "session_id"],
        currentDate: now(),
      })
      allow(
        typeof payload.sub === "string" &&
          uuid.test(payload.sub) &&
          payload.role === "authenticated" &&
          payload.is_anonymous === false,
        401,
        "UNAUTHENTICATED",
      )
      return payload.sub
    } catch {
      throw new Failure(401, "UNAUTHENTICATED")
    }
  }
}

export function issuerAuthenticator(issuer: string, verify = issuerVerifier(issuer)) {
  return async (db: Database, authorization: string | undefined, now: Clock): Promise<Principal> => {
    const subject = await verify(authorization, now)
    const owner = await one<{ id: string; business_id: string; role: Role }>(
      db,
      `SELECT p.id, p.business_id, p.role FROM staff_identity i JOIN person p ON p.id = i.person_id
       WHERE i.issuer = ? AND i.subject = ? AND i.revoked_at IS NULL AND p.disabled_at IS NULL`,
      issuer,
      subject,
    )
    allow(owner, 403, "ACCESS_NOT_PROVISIONED")
    return { personId: owner.id, businessId: owner.business_id, role: owner.role, sessionDigest: "" }
  }
}

/** Operator enrollment uses a verified issuer subject and an explicit immutable staff ID. */
export async function linkStaff(db: Database, issuer: string, subject: string, personId: string, now: Clock) {
  allow(uuid.test(subject) && uuid.test(personId), 422, "IDENTITY_INVALID")
  const person = await one(db, "SELECT id FROM person WHERE id = ? AND disabled_at IS NULL", personId)
  allow(person, 404, "PERSON_UNAVAILABLE")
  await run(
    db,
    "INSERT INTO staff_identity (issuer, subject, person_id, linked_at) VALUES (?,?,?,?)",
    issuer,
    subject,
    personId,
    now().toISOString(),
  )
}
