import { mkdirSync } from "node:fs"
import { dirname } from "node:path"
import { loadConfig } from "./config.ts"
import { openDatabase } from "./db.ts"
import { createApi } from "./http.ts"
import { migrate } from "./migrate.ts"

const config = loadConfig(process.env)
mkdirSync(dirname(config.databasePath), { recursive: true })
const db = openDatabase(config.databasePath)
migrate(db)
const server = createApi(db, { log: (line) => process.stdout.write(`${line}\n`) })
server.requestTimeout = 30_000
server.headersTimeout = 10_000
server.listen(config.port, config.host, () => {
  const event = { event: "listening", host: config.host, port: config.port, environment: config.environment }
  process.stdout.write(`${JSON.stringify(event)}\n`)
})

function stop() {
  server.close(() => {
    db.close()
    process.stdout.write(`${JSON.stringify({ event: "stopped" })}\n`)
  })
  server.closeIdleConnections()
  setTimeout(() => server.closeAllConnections(), 5_000).unref()
}
process.once("SIGINT", stop)
process.once("SIGTERM", stop)
