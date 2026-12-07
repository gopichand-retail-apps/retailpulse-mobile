import { mkdtempSync, readFileSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { openDatabase } from "../../server/db.ts"
import { bootstrapOwner } from "../../server/identity/bootstrap.ts"
import { addLocation, addMember } from "../../server/identity/directory.ts"
import { authenticate, type Principal, signIn } from "../../server/identity/sessions.ts"
import { migrate } from "../../server/migrate.ts"

/** Test-only helpers. Every world uses its own temporary SQLite file and synthetic identities. */
export const fixtureS01 = readFileSync(
  new URL("../../fixtures/synthetic/sales-export-s01-v1.csv", import.meta.url),
  "utf8",
)

export const header =
  "document_id,document_revision,line_id,line_type,location_code,business_date,sku,currency,net_amount_minor," +
  "amount_basis,original_document_id,original_line_id"

export function exportOf(...rows: string[]) {
  return [header, ...rows].join("\n")
}

export class TestClock {
  current: Date
  constructor(iso = "2026-11-10T15:00:00.000Z") {
    this.current = new Date(iso)
  }
  readonly now = () => new Date(this.current.getTime())
  advance(milliseconds: number) {
    this.current = new Date(this.current.getTime() + milliseconds)
  }
}

export function tempDatabasePath() {
  const directory = mkdtempSync(join(tmpdir(), "retailpulse-test-"))
  return {
    path: join(directory, "reporting.sqlite"),
    cleanup: () => rmSync(directory, { recursive: true, force: true }),
  }
}

export const passwords = {
  owner: "synthetic-owner-passphrase-1",
  manager: "synthetic-manager-passphrase-2",
  viewer: "synthetic-viewer-passphrase-3",
  quay: "synthetic-quay-passphrase-4",
}

export async function principalFor(
  db: ReturnType<typeof openDatabase>,
  login: string,
  password: string,
  clock: TestClock,
) {
  const session = await signIn(db, { login, password }, clock.now)
  return await authenticate(db, `Bearer ${session.token}`, clock.now)
}

export type World = Awaited<ReturnType<typeof createWorld>>

export async function createWorld(clock = new TestClock()) {
  const file = tempDatabasePath()
  const db = openDatabase(file.path)
  migrate(db)
  const boot = await bootstrapOwner(
    db,
    {
      businessName: "Synthetic Tea Co",
      ownerLogin: "owner@retailpulse.test",
      ownerName: "Synthetic Owner",
      password: passwords.owner,
      location: { code: "S01", name: "Harbor Street", timeZone: "America/New_York", currency: "USD" },
      sourceName: "Register export",
    },
    clock.now,
  )
  const owner: Principal = await principalFor(db, "owner@retailpulse.test", passwords.owner, clock)
  const s02 = await addLocation(
    db,
    owner,
    { code: "S02", name: "Mill Road", timeZone: "America/Chicago", currency: "USD" },
    clock.now,
  )
  await addMember(
    db,
    owner,
    {
      login: "manager.s01@retailpulse.test",
      displayName: "Synthetic Manager",
      role: "location_manager",
      password: passwords.manager,
      locationIds: [boot.locationId],
    },
    clock.now,
  )
  await addMember(
    db,
    owner,
    {
      login: "viewer.s01@retailpulse.test",
      displayName: "Synthetic Viewer",
      role: "restricted_viewer",
      password: passwords.viewer,
      locationIds: [boot.locationId],
    },
    clock.now,
  )
  const manager = await principalFor(db, "manager.s01@retailpulse.test", passwords.manager, clock)
  const viewer = await principalFor(db, "viewer.s01@retailpulse.test", passwords.viewer, clock)
  return {
    db,
    clock,
    file,
    owner,
    manager,
    viewer,
    s01: boot.locationId,
    s02: s02.id,
    sourceId: boot.sourceId,
    close() {
      db.close()
      file.cleanup()
    },
  }
}
