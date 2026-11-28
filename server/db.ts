import { DatabaseSync, type SQLInputValue } from "node:sqlite"
import { Failure } from "./failure.ts"

export type Database = DatabaseSync
export type Param = SQLInputValue

/**
 * Opens the single local reporting database. This process is its one coordinated writer; WAL lets reads
 * proceed while a write transaction runs, and the busy timeout bounds waits for another connection.
 */
export function openDatabase(path: string, options: { busyTimeoutMs?: number } = {}): Database {
  const db = new DatabaseSync(path, { enableForeignKeyConstraints: true })
  db.exec(`PRAGMA busy_timeout = ${Math.trunc(options.busyTimeoutMs ?? 5000)}`)
  db.exec("PRAGMA journal_mode = WAL")
  db.exec("PRAGMA synchronous = FULL")
  return db
}

/** Rows come from this service's own constrained schema; this is the single typed cast point. */
export function one<T>(db: Database, sql: string, ...params: Param[]): T | undefined {
  return db.prepare(sql).get(...params) as T | undefined
}

export function many<T>(db: Database, sql: string, ...params: Param[]): T[] {
  return db.prepare(sql).all(...params) as T[]
}

export function run(db: Database, sql: string, ...params: Param[]) {
  return db.prepare(sql).run(...params)
}

/** SQLITE_CONSTRAINT_UNIQUE (2067) or SQLITE_CONSTRAINT_PRIMARYKEY (1555). */
export function isUniqueViolation(error: unknown) {
  return error instanceof Error && "errcode" in error && (error.errcode === 2067 || error.errcode === 1555)
}

function isBusy(error: unknown) {
  return error instanceof Error && "errcode" in error && (error.errcode === 5 || error.errcode === 6)
}

/** Runs work in one IMMEDIATE transaction so the write lock is taken before any read-then-write decision. */
export function transact<T>(db: Database, work: () => T): T {
  try {
    db.exec("BEGIN IMMEDIATE")
  } catch (error) {
    if (isBusy(error)) throw new Failure(503, "SERVICE_BUSY")
    throw error
  }
  try {
    const result = work()
    db.exec("COMMIT")
    return result
  } catch (error) {
    if (db.isTransaction) db.exec("ROLLBACK")
    if (isBusy(error)) throw new Failure(503, "SERVICE_BUSY")
    throw error
  }
}
