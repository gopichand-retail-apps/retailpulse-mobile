import { AsyncLocalStorage } from "node:async_hooks"
import { type Database, run } from "./db.ts"

export type Clock = () => Date

const requestContext = new AsyncLocalStorage<{ correlationId: string }>()

/** The HTTP layer runs each request inside this context so audit rows carry its correlation ID. */
export function withCorrelation<T>(correlationId: string, work: () => T): T {
  return requestContext.run({ correlationId }, work)
}

export type AuditEntry = {
  businessId: string | null
  actorId: string | null
  action: string
  target: string | null
  result: string
}

/** Privileged successes and denials. Never record passwords, tokens, file contents or row values. */
export async function audit(db: Database, entry: AuditEntry, now: Clock) {
  await run(
    db,
    "INSERT INTO audit_event (business_id, actor_id, action, target, result, correlation_id, at) VALUES (?,?,?,?,?,?,?)",
    entry.businessId,
    entry.actorId,
    entry.action,
    entry.target,
    entry.result,
    requestContext.getStore()?.correlationId ?? null,
    now().toISOString(),
  )
}
