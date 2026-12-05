import pg from "pg"
import type { Param } from "./db.ts"
import { Failure } from "./failure.ts"
import type { Principal } from "./identity/sessions.ts"

function exactNumber(text: string): number {
  const value = Number(text)
  if (!Number.isSafeInteger(value)) throw new Error("Non-integer or unsafe PostgreSQL report value.")
  return value
}

function placeholders(sql: string) {
  let index = 0
  return sql.replaceAll("?", () => `$${++index}`)
}

/** One checked-out transaction. Only service-owned SQL goes through the positional parameter adapter. */
export class PostgresTransaction {
  private readonly client: pg.PoolClient

  constructor(client: pg.PoolClient) {
    this.client = client
  }

  async rows<T>(sql: string, params: Param[] = []): Promise<T[]> {
    return (await this.client.query(placeholders(sql), params)).rows as T[]
  }

  async run(sql: string, params: Param[]) {
    return { changes: (await this.client.query(placeholders(sql), params)).rowCount ?? 0 }
  }

  async exec(sql: string) {
    await this.client.query(sql)
  }

  async setScope(principal: Principal) {
    await this.rows(
      "SELECT set_config('retailpulse.business_id', ?, true), set_config('retailpulse.actor_id', ?, true)",
      [principal.businessId, principal.personId],
    )
  }

  async savepoint<T>(work: () => Promise<T>): Promise<T> {
    await this.exec("SAVEPOINT domain_write")
    try {
      const result = await work()
      await this.exec("RELEASE SAVEPOINT domain_write")
      return result
    } catch (error) {
      await this.exec("ROLLBACK TO SAVEPOINT domain_write")
      await this.exec("RELEASE SAVEPOINT domain_write")
      throw error
    }
  }
}

export class PostgresStore {
  private readonly pool: pg.Pool

  constructor(connectionString: string, { local = false, max = 4 } = {}) {
    const url = URL.parse(connectionString)
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url?.hostname ?? "")
    if (
      !url ||
      !["postgresql:", "postgres:"].includes(url.protocol) ||
      !url.username ||
      !url.pathname.slice(1) ||
      url.search ||
      url.hash ||
      (local ? !loopback : loopback || !url.password)
    ) {
      throw new Error("Provide a scoped PostgreSQL URL without query options for this profile.")
    }
    this.pool = new pg.Pool({
      connectionString,
      ssl: local ? false : { rejectUnauthorized: true },
      max,
      connectionTimeoutMillis: 5000,
      idleTimeoutMillis: 10000,
      types: {
        getTypeParser: (oid, format) =>
          oid === 20 || oid === 1700 ? exactNumber : pg.types.getTypeParser(oid, format),
      },
    })
    this.pool.on("error", () => process.stderr.write('{"event":"postgres_idle_connection_error"}\n'))
  }

  async transaction<T>(work: (db: PostgresTransaction) => Promise<T>): Promise<T> {
    let client: pg.PoolClient
    try {
      client = await this.pool.connect()
    } catch {
      throw new Failure(503, "STORAGE_UNAVAILABLE")
    }
    let discard = false
    try {
      await client.query("BEGIN")
      await client.query("SET LOCAL search_path = retailpulse, pg_catalog")
      await client.query("SET LOCAL lock_timeout = '4s'")
      await client.query("SET LOCAL statement_timeout = '12s'")
      await client.query("SET LOCAL idle_in_transaction_session_timeout = '15s'")
      const result = await work(new PostgresTransaction(client))
      await client.query("COMMIT")
      return result
    } catch (error) {
      try {
        await client.query("ROLLBACK")
      } catch {
        discard = true
      }
      if (
        error instanceof Error &&
        "code" in error &&
        ["55P03", "57014", "40P01", "40001"].includes(String(error.code))
      ) {
        throw new Failure(503, "SERVICE_BUSY")
      }
      throw error
    } finally {
      client.release(discard)
    }
  }

  close() {
    return this.pool.end()
  }
}
