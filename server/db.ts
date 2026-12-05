import { DatabaseSync, type SQLInputValue } from "node:sqlite"
import { Failure } from "./failure.ts"
import type { PostgresTransaction } from "./postgres.ts"

export type Database = DatabaseSync | PostgresTransaction
export type Param = SQLInputValue

export function openDatabase(path: string, options: { busyTimeoutMs?: number } = {}) {
  const db = new DatabaseSync(path, { enableForeignKeyConstraints: true })
  db.exec(`PRAGMA busy_timeout = ${Math.trunc(options.busyTimeoutMs ?? 5000)}`)
  db.exec("PRAGMA journal_mode = WAL")
  db.exec("PRAGMA synchronous = FULL")
  return db
}

export function sqliteOne<T>(db: DatabaseSync, sql: string, ...params: Param[]): T | undefined {
  return db.prepare(sql).get(...params) as T | undefined
}

export async function one<T>(db: Database, sql: string, ...params: Param[]): Promise<T | undefined> {
  return db instanceof DatabaseSync ? sqliteOne<T>(db, sql, ...params) : (await db.rows<T>(sql, params))[0]
}

export async function many<T>(db: Database, sql: string, ...params: Param[]): Promise<T[]> {
  return db instanceof DatabaseSync ? (db.prepare(sql).all(...params) as T[]) : db.rows<T>(sql, params)
}

export async function run(db: Database, sql: string, ...params: Param[]) {
  return db instanceof DatabaseSync ? db.prepare(sql).run(...params) : db.run(sql, params)
}

export function isUniqueViolation(error: unknown) {
  return (
    error instanceof Error &&
    (("errcode" in error && (error.errcode === 2067 || error.errcode === 1555)) ||
      ("code" in error && error.code === "23505"))
  )
}

function sqliteBusy(error: unknown) {
  return error instanceof Error && "errcode" in error && (error.errcode === 5 || error.errcode === 6)
}

export async function transact<T>(db: Database, work: () => Promise<T>): Promise<T> {
  if (!(db instanceof DatabaseSync)) return db.savepoint(work)
  try {
    db.exec("BEGIN IMMEDIATE")
  } catch (error) {
    if (sqliteBusy(error)) throw new Failure(503, "SERVICE_BUSY")
    throw error
  }
  try {
    const result = await work()
    db.exec("COMMIT")
    return result
  } catch (error) {
    if (db.isTransaction) db.exec("ROLLBACK")
    if (sqliteBusy(error)) throw new Failure(503, "SERVICE_BUSY")
    throw error
  }
}

export async function lockBusiness(db: Database, businessId: string) {
  if (!(db instanceof DatabaseSync)) {
    await db.rows("SELECT id FROM business WHERE id = ? FOR UPDATE", [businessId])
  }
}
