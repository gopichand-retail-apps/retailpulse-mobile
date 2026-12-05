import { mkdirSync } from "node:fs"
import { dirname } from "node:path"
import { loadConfig } from "./config.ts"
import { openDatabase } from "./db.ts"
import { createApi } from "./http.ts"
import { migrate, schemaVersion } from "./migrate.ts"
import { PostgresStore } from "./postgres.ts"
import { postgresVersion } from "./postgres-migrate.ts"

const config = loadConfig(process.env)
const pgUrl = process.env.RETAILPULSE_IT_POSTGRES_URL
const db = pgUrl && config.environment === "it" ? new PostgresStore(pgUrl, { local: true }) : openLocal()
function openLocal() {
  if (pgUrl) throw new Error("RETAILPULSE_IT_POSTGRES_URL is restricted to IT.")
  mkdirSync(dirname(config.databasePath), { recursive: true })
  const local = openDatabase(config.databasePath)
  migrate(local)
  return local
}
if (db instanceof PostgresStore && (await db.transaction(postgresVersion)) !== schemaVersion) {
  await db.close()
  throw new Error("IT PostgreSQL schema requires migration.")
}
const server = createApi(db, { log: (line) => process.stdout.write(`${line}\n`) })
server.requestTimeout = 30_000
server.headersTimeout = 10_000
server.listen(config.port, config.host, () => {
  const event = { event: "listening", host: config.host, port: config.port, environment: config.environment }
  process.stdout.write(`${JSON.stringify(event)}\n`)
})

function stop() {
  server.close(() => {
    void db.close()
    process.stdout.write(`${JSON.stringify({ event: "stopped" })}\n`)
  })
  server.closeIdleConnections()
  setTimeout(() => server.closeAllConnections(), 5_000).unref()
}
process.once("SIGINT", stop)
process.once("SIGTERM", stop)
