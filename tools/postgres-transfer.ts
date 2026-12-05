import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { readFileSync } from "node:fs"
import { DatabaseSync } from "node:sqlite"
import { parseIssuer } from "../server/config.ts"
import type { Param } from "../server/db.ts"
import { issuerVerifier, linkStaff } from "../server/identity/issuer.ts"
import { currentSchemaVersion, schemaVersion } from "../server/migrate.ts"
import { PostgresStore, type PostgresTransaction } from "../server/postgres.ts"
import { migratePostgres, postgresVersion } from "../server/postgres-migrate.ts"

const tables = [
  ["business", "id"],
  ["location", "id"],
  ["person", "id"],
  ["location_grant", "person_id, location_id"],
  ["data_source", "id"],
  ["import_preview", "id"],
  ["import_batch", "id"],
  ["sales_fact", "id"],
  ["report_snapshot", "id"],
  ["audit_event", "id"],
  ["import_receipt_alias", "preview_id"],
  ["staff_identity", "issuer, subject"],
] as const
type Row = Record<string, Param>

function canonical(row: Row) {
  return JSON.stringify(
    Object.entries(row)
      .sort(([a], [b]) => a.localeCompare(b))
      .map(([key, value]) => [key, value instanceof Uint8Array ? Buffer.from(value).toString("hex") : value]),
  )
}

const totalsSql = `SELECT location_id, currency, count(*) AS lines, sum(net_minor) AS minor
  FROM sales_fact WHERE superseded_revision IS NULL GROUP BY location_id, currency ORDER BY location_id, currency`

async function copyTable(source: DatabaseSync, db: PostgresTransaction, table: string, order: string) {
  const sourceHash = createHash("sha256")
  const targetHash = createHash("sha256")
  const query = `SELECT * FROM ${table} ORDER BY ${order}`
  const statement = source.prepare(query)
  const columns = statement.columns().map((col) => col.name)
  let block: Row[] = []
  let count = 0
  async function flush() {
    if (block.length === 0) return
    const tuple = `(${columns.map(() => "?").join(",")})`
    await db.run(
      `INSERT INTO ${table} (${columns.join(",")}) VALUES ${block.map(() => tuple).join(",")}`,
      block.flatMap((row) => columns.map((column) => row[column] ?? null)),
    )
    block = []
  }
  for (const row of statement.iterate()) {
    sourceHash.update(canonical(row)).update("\n")
    block.push(row)
    count++
    if (block.length === 200) await flush()
  }
  await flush()
  // Cursors avoid materializing a book with historical versions in RAM.
  await db.exec(`DECLARE migration_verify NO SCROLL CURSOR FOR ${query}`)
  let verified = 0
  while (true) {
    const rows = await db.rows<Row>("FETCH FORWARD 200 FROM migration_verify")
    if (!rows.length) break
    verified += rows.length
    for (const row of rows) targetHash.update(canonical(row)).update("\n")
  }
  await db.exec("CLOSE migration_verify")
  const sha256 = sourceHash.digest("hex")
  assert.equal(verified, count, table)
  assert.equal(targetHash.digest("hex"), sha256, table)
  return { count, sha256 }
}

/** Copy one consistent SQLite snapshot into a clean PostgreSQL target. Check every row before publishing it. */
export async function transferSqlite(path: string, target: PostgresStore) {
  const source = new DatabaseSync(path, { readOnly: true, enableForeignKeyConstraints: true })
  try {
    source.exec("BEGIN")
    if (
      currentSchemaVersion(source) !== schemaVersion ||
      source.prepare("PRAGMA foreign_key_check").get() ||
      source.prepare("PRAGMA quick_check").get()?.quick_check !== "ok"
    ) {
      throw new Error("Create and migrate a verified SQLite backup copy before transferring.")
    }
    const key = source.prepare("SELECT cursor_key FROM server_secret WHERE id = 1").get()?.cursor_key
    if (!(key instanceof Uint8Array) || key.byteLength !== 32) throw new Error("SQLite cursor key missing.")
    return await target.transaction(async (db) => {
      await db.exec("SELECT pg_advisory_xact_lock(754628310144603001)")
      // Prevent a concurrent bootstrap, import, or recompute on the shadow target.
      await db.exec("LOCK TABLE business IN ACCESS EXCLUSIVE MODE")
      if (
        (await postgresVersion(db)) !== schemaVersion ||
        (await db.rows("SELECT 1 FROM business LIMIT 1")).length
      ) {
        throw new Error("The PostgreSQL target must be migrated and empty.")
      }
      const results: Record<string, { count: number; sha256: string }> = {}
      for (const [table, order] of tables) results[table] = await copyTable(source, db, table, order)
      await db.run("UPDATE server_secret SET cursor_key = ? WHERE id = 1", [Buffer.from(key)])
      for (const table of ["sales_fact", "audit_event"]) {
        await db.exec(
          `SELECT setval(pg_get_serial_sequence('${table}', 'id'), coalesce(max(id), 1), count(*) > 0) FROM ${table}`,
        )
      }
      const totals = await db.rows<Row>(totalsSql)
      assert.deepEqual(totals.map(canonical), source.prepare(totalsSql).all().map(canonical))
      return { schemaVersion, tables: results, totals }
    })
  } finally {
    source.close()
  }
}

if (import.meta.main) {
  const [command, source, personId] = process.argv.slice(2)
  const url = process.env.RETAILPULSE_PG_MIGRATION_URL
  if (
    !url ||
    (command !== "migrate" && !((command === "transfer" || (command === "link" && personId)) && source))
  ) {
    throw new Error(
      "Use postgres-transfer.ts migrate | transfer <verified SQLite copy> | link <access-token-file> <staff-id>.",
    )
  }
  const target = new PostgresStore(url, { local: process.env.RETAILPULSE_ENV === "it" })
  try {
    if (command === "link" && source && personId) {
      const issuer = parseIssuer(process.env.RETAILPULSE_AUTH_ISSUER)
      const now = () => new Date()
      const subject = await issuerVerifier(issuer)(`Bearer ${readFileSync(source, "utf8").trim()}`, now)
      await target.transaction((db) => linkStaff(db, issuer, subject, personId, now))
      process.stdout.write("Verified issuer subject linked.\n")
    } else if (command === "migrate" || source) {
      const result =
        source && command === "transfer" ? await transferSqlite(source, target) : await migratePostgres(target)
      process.stdout.write(`${JSON.stringify(result)}\n`)
    }
  } finally {
    await target.close()
  }
}
