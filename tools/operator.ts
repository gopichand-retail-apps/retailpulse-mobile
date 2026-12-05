import { randomBytes } from "node:crypto"
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs"
import { dirname, join } from "node:path"
import { loadConfig, loadServiceConfig } from "../server/config.ts"
import { type Database, openDatabase } from "../server/db.ts"
import { bootstrapOwner } from "../server/identity/bootstrap.ts"
import { addLocation, addMember } from "../server/identity/directory.ts"
import { authenticate, signIn } from "../server/identity/sessions.ts"
import { migrate } from "../server/migrate.ts"
import { PostgresStore } from "../server/postgres.ts"
import { migratePostgres } from "../server/postgres-migrate.ts"
import { recover, recoveryKey } from "./recovery.ts"

/**
 * Local operator commands. They use the same service modules as the API and never print passwords.
 *   migrate                              apply schema migrations to RETAILPULSE_DB
 *   bootstrap <spec.json> <password.txt> single-use first-owner enrollment for an empty instance
 *   it-setup                             create a fresh synthetic IT book (RETAILPULSE_ENV=it only)
 */
const [command, specPath, passwordPath, keyPath] = process.argv.slice(2)
function operatorConfig() {
  if (process.env.RETAILPULSE_ENV !== "rehearsal") return loadConfig(process.env)
  const config = loadServiceConfig(process.env)
  if (config.environment !== "rehearsal") throw new Error("Use the PostgreSQL operator for production.")
  return config
}
const config = operatorConfig()
const now = () => new Date()

async function itSetup() {
  if (config.environment !== "it") throw new Error("it-setup runs only with RETAILPULSE_ENV=it.")
  const pgUrl = process.env.RETAILPULSE_IT_POSTGRES_URL
  if (existsSync(config.databasePath)) throw new Error("The IT database already exists; it is never overwritten.")
  mkdirSync(dirname(config.databasePath), { recursive: true })
  const seed = async (db: Database) => {
    const secret = () => randomBytes(18).toString("base64url")
    const people = {
      owner: { login: "owner@retailpulse.test", password: secret() },
      manager: { login: "manager.s01@retailpulse.test", password: secret() },
      viewer: { login: "viewer.s01@retailpulse.test", password: secret() },
    }
    const boot = await bootstrapOwner(
      db,
      {
        businessName: "Synthetic Tea Co",
        ownerLogin: people.owner.login,
        ownerName: "Synthetic Owner",
        password: people.owner.password,
        location: { code: "S01", name: "Harbor Street", timeZone: "America/New_York", currency: "USD" },
        sourceName: "Register export",
      },
      now,
    )
    const session = await signIn(db, people.owner, now)
    const owner = await authenticate(db, `Bearer ${session.token}`, now)
    const s02 = await addLocation(
      db,
      owner,
      { code: "S02", name: "Mill Road", timeZone: "America/Chicago", currency: "USD" },
      now,
    )
    for (const [key, role, name] of [
      ["manager", "location_manager", "Synthetic Manager"],
      ["viewer", "restricted_viewer", "Synthetic Viewer"],
    ] as const) {
      const person = people[key]
      await addMember(db, owner, { ...person, displayName: name, role, locationIds: [boot.locationId] }, now)
    }
    return { ...people, s01: boot.locationId, s02: s02.id }
  }
  let people: Awaited<ReturnType<typeof seed>>
  if (pgUrl) {
    const store = new PostgresStore(pgUrl, { local: true })
    try {
      await migratePostgres(store)
      people = await store.transaction(seed)
    } finally {
      await store.close()
    }
  } else {
    const local = openDatabase(config.databasePath)
    try {
      migrate(local)
      people = await seed(local)
    } finally {
      local.close()
    }
  }
  const output = join(dirname(config.databasePath), "credentials.json")
  writeFileSync(output, `${JSON.stringify(people, null, 2)}\n`, {
    flag: "wx",
    mode: 0o600,
  })
  process.stdout.write(`Synthetic IT book created. Credentials were written to ${output}.\n`)
}

async function main() {
  if ((command === "backup" || command === "restore") && specPath && passwordPath && keyPath) {
    const key = recoveryKey(readFileSync(keyPath, "utf8"))
    try {
      const version = await recover(command, specPath, passwordPath, key)
      process.stdout.write(`${JSON.stringify({ event: command, schemaVersion: version })}\n`)
    } finally {
      key.fill(0)
    }
  } else if (command === "migrate") {
    const db = openDatabase(config.databasePath)
    process.stdout.write(`Schema version ${migrate(db)}.\n`)
    db.close()
  } else if (command === "bootstrap" && specPath && passwordPath) {
    mkdirSync(dirname(config.databasePath), { recursive: true, mode: 0o700 })
    const db = openDatabase(config.databasePath)
    try {
      migrate(db)
      const spec = JSON.parse(readFileSync(specPath, "utf8")) as Record<string, unknown>
      const password = readFileSync(passwordPath, "utf8").trim()
      const ids = await bootstrapOwner(db, { ...spec, password }, now)
      process.stdout.write(`${JSON.stringify({ bootstrapped: true, ...ids })}\n`)
    } finally {
      db.close()
    }
  } else if (command === "it-setup") await itSetup()
  else
    throw new Error(
      "Use: migrate | bootstrap <spec> <password-file> | it-setup | backup/restore <source> <target> <key-file>",
    )
}

await main()
