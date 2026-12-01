import { readFileSync } from "node:fs"
import { DatabaseSync } from "node:sqlite"
import { X509Certificate } from "node:crypto"
import { loadServiceConfig } from "./config.ts"
import { openDatabase, one } from "./db.ts"
import { createApi } from "./http.ts"
import { currentSchemaVersion, schemaVersion } from "./migrate.ts"

const config = loadServiceConfig(process.env)
const cert = readFileSync(config.certificatePath)
const key = readFileSync(config.keyPath)
const leaf = new X509Certificate(cert)
if (
  !leaf.checkHost(config.origin.hostname, { subject: "never" }) ||
  Date.now() < Date.parse(leaf.validFrom) ||
  Date.now() >= Date.parse(leaf.validTo)
) {
  throw new Error("The TLS certificate must be current and match RETAILPULSE_ORIGIN.")
}

// Require an explicitly migrated and enrolled volume before opening the writer.
const probe = new DatabaseSync(config.databasePath, { readOnly: true })
try {
  if (currentSchemaVersion(probe) !== schemaVersion || !one(probe, "SELECT 1 FROM business LIMIT 1")) {
    throw new Error("Migrate and enroll the reporting database before serving HTTPS.")
  }
} finally {
  probe.close()
}

const db = openDatabase(config.databasePath)
const server = createApi(db, {
  tls: { authority: config.origin.host, credentials: { cert, key } },
  log: (line) => process.stdout.write(`${line}\n`),
})
server.requestTimeout = 30_000
server.headersTimeout = 10_000
server.maxConnections = 100
server.listen(config.port, config.host, () => {
  process.stdout.write(
    `${JSON.stringify({ event: "listening", profile: config.environment, port: config.port })}\n`,
  )
})

function stop() {
  server.close(() => db.close())
  server.closeIdleConnections()
  setTimeout(() => server.closeAllConnections(), 5_000).unref()
}
process.once("SIGINT", stop)
process.once("SIGTERM", stop)
