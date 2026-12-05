import { createHmac, timingSafeEqual } from "node:crypto"
import { type Database, one } from "../db.ts"
import { allow, Failure } from "../failure.ts"

export type Position = { date: string; id: number }

async function key(db: Database): Promise<Uint8Array> {
  const row = await one<{ cursor_key: Uint8Array }>(db, "SELECT cursor_key FROM server_secret WHERE id = 1")
  allow(row, 503, "SCHEMA_UNAVAILABLE")
  return row.cursor_key
}

const mac = async (db: Database, snapshotId: string, payload: string) =>
  createHmac("sha256", await key(db))
    .update(`${snapshotId}|${payload}`)
    .digest()

/** Opaque, signed and bound to one snapshot: a cursor cannot widen scope or move to another snapshot. */
export async function sealCursor(db: Database, snapshotId: string, position: Position): Promise<string> {
  const payload = `${position.date}|${position.id}`
  return `${Buffer.from(payload).toString("base64url")}.${(await mac(db, snapshotId, payload)).toString("base64url")}`
}

export async function openCursor(db: Database, snapshotId: string, cursor: string): Promise<Position> {
  const [encoded = "", signature = ""] = cursor.split(".")
  const payload = Buffer.from(encoded, "base64url").toString("utf8")
  const given = Buffer.from(signature, "base64url")
  const expected = await mac(db, snapshotId, payload)
  const match = /^(\d{4}-\d{2}-\d{2})\|([1-9]\d{0,15})$/.exec(payload)
  const canonical =
    Buffer.from(payload).toString("base64url") === encoded && given.toString("base64url") === signature
  if (
    !match?.[1] ||
    !match[2] ||
    !canonical ||
    given.length !== expected.length ||
    !timingSafeEqual(given, expected)
  ) {
    throw new Failure(400, "INVALID_CURSOR")
  }
  return { date: match[1], id: Number(match[2]) }
}
