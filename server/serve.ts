import { X509Certificate } from "node:crypto"
import { readFileSync } from "node:fs"
import { DatabaseSync } from "node:sqlite"
import { loadServiceConfig } from "./config.ts"
import { one, openDatabase, sqliteOne } from "./db.ts"
import { createApi } from "./http.ts"
import { issuerAuthenticator } from "./identity/issuer.ts"
import { currentSchemaVersion, schemaVersion } from "./migrate.ts"
import { PostgresStore } from "./postgres.ts"
import { postgresVersion } from "./postgres-migrate.ts"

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

const db =
  config.environment === "production"
    ? await openProduction(config.postgresUrl)
    : openRehearsal(config.databasePath)

async function openProduction(url: string) {
  const store = new PostgresStore(url)
  try {
    await store.transaction(async (db) => {
      if (
        (await postgresVersion(db)) !== schemaVersion ||
        !(await one(db, "SELECT 1 FROM staff_identity WHERE revoked_at IS NULL LIMIT 1"))
      ) {
        throw new Error("Migrate and enroll active staff before serving production HTTPS.")
      }
    })
    return store
  } catch (error) {
    await store.close()
    throw error
  }
}

function openRehearsal(path: string) {
  const probe = new DatabaseSync(path, { readOnly: true })
  try {
    if (currentSchemaVersion(probe) !== schemaVersion || !sqliteOne(probe, "SELECT 1 FROM business LIMIT 1")) {
      throw new Error("Migrate and enroll the rehearsal database before serving HTTPS.")
    }
  } finally {
    probe.close()
  }
  return openDatabase(path)
}
const server = createApi(db, {
  ...(config.environment === "production" ? { authenticate: issuerAuthenticator(config.issuer) } : {}),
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
  server.close(() => {
    void db.close()
  })
  server.closeIdleConnections()
  setTimeout(() => server.closeAllConnections(), 5_000).unref()
}
process.once("SIGINT", stop)
process.once("SIGTERM", stop)
