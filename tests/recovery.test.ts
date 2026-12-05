import assert from "node:assert/strict"
import { randomBytes } from "node:crypto"
import { existsSync, readFileSync, writeFileSync } from "node:fs"
import { dirname, join } from "node:path"
import { test } from "node:test"
import { many, openDatabase } from "../server/db.ts"
import { authenticate } from "../server/identity/sessions.ts"
import { commitImport, previewImport } from "../server/ingest/imports.ts"
import { netSalesRows, netSalesSeries } from "../server/reporting/net-sales.ts"
import { recover } from "../tools/recovery.ts"
import { createWorld, exportOf, fixtureS01, passwords, principalFor } from "./support/world.ts"

test("restores a WAL snapshot with exact facts, current grants and historical drill-down", async (context) => {
  const world = await createWorld()
  context.after(() => world.close())
  const scope = { sourceId: world.sourceId, locationId: world.s01, completeCoverage: true, includesReturns: true }
  const first = await previewImport(
    world.db,
    world.owner,
    {
      ...scope,
      csv: fixtureS01,
      coverageFrom: "2026-11-02",
      coverageToExclusive: "2026-11-07",
    },
    world.clock.now,
  )
  const receipt = await commitImport(world.db, world.owner, first.previewId, world.clock.now)
  const filter = { locationId: world.s01, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-10" }
  const prior = await netSalesSeries(world.db, world.manager, filter, world.clock.now)
  const firstPage = await netSalesRows(
    world.db,
    world.manager,
    { snapshotId: prior.snapshotId, limit: 1 },
    world.clock.now,
  )
  assert.ok(firstPage.nextCursor)
  const offset = await previewImport(
    world.db,
    world.owner,
    {
      ...scope,
      completeCoverage: false,
      csv: exportOf(
        "LATE,1,L1,sale,S01,2026-11-09,TEA,USD,500,net_ex_tax,,",
        "RETURN-LATE,1,L1,return,S01,2026-11-09,TEA,USD,-500,net_ex_tax,LATE,L1",
      ),
      coverageFrom: "2026-11-09",
      coverageToExclusive: "2026-11-10",
    },
    world.clock.now,
  )
  const latest = await commitImport(world.db, world.owner, offset.previewId, world.clock.now)
  const facts =
    "SELECT id, source_id, revision, superseded_revision, business_date, currency, net_minor FROM sales_fact ORDER BY id"
  const totals =
    "SELECT currency, sum(net_minor) AS minor FROM sales_fact WHERE superseded_revision IS NULL GROUP BY currency"
  const folder = dirname(world.file.path)
  const key = randomBytes(32)
  const encrypted = join(folder, "nightly.rpbackup")
  const recovered = join(folder, "recovered.sqlite")
  assert.equal(await recover("backup", world.file.path, encrypted, key), 4)
  assert.equal(await recover("restore", encrypted, recovered, key), 4)
  await assert.rejects(recover("restore", encrypted, world.file.path, key), /overwrites/)
  await assert.rejects(recover("restore", encrypted, join(folder, "wrong.sqlite"), randomBytes(32)))
  const corrupt = readFileSync(encrypted)
  corrupt[32] = corrupt.readUInt8(32) ^ 1
  const damaged = join(folder, "damaged.rpbackup")
  writeFileSync(damaged, corrupt)
  await assert.rejects(recover("restore", damaged, join(folder, "wrong.sqlite"), key))
  assert.equal(existsSync(join(folder, "wrong.sqlite")), false)

  const db = openDatabase(recovered)
  try {
    assert.deepEqual(await many(db, facts), await many(world.db, facts))
    assert.deepEqual(
      (await many<{ currency: string; minor: number }>(db, totals)).map((row) => ({ ...row })),
      [
        { currency: "CAD", minor: 4200 },
        { currency: "USD", minor: 6049 },
      ],
    )
    await assert.rejects(async () => await authenticate(db, "Bearer invalid", world.clock.now))
    assert.deepEqual(await many(db, "SELECT * FROM session"), [])
    const manager = await principalFor(db, "manager.s01@retailpulse.test", passwords.manager, world.clock)
    const viewer = await principalFor(db, "viewer.s01@retailpulse.test", passwords.viewer, world.clock)
    const owner = await principalFor(db, "owner@retailpulse.test", passwords.owner, world.clock)
    const oldQuery = { snapshotId: prior.snapshotId, cursor: firstPage.nextCursor, limit: 50 }
    assert.deepEqual(
      await netSalesRows(db, manager, oldQuery, world.clock.now),
      await netSalesRows(world.db, world.manager, oldQuery, world.clock.now),
    )
    const series = await netSalesSeries(db, viewer, { ...filter, currency: "USD" }, world.clock.now)
    assert.equal(series.revision, latest.revision)
    assert.deepEqual(series.currencies[0]?.points.at(-1), {
      start: "2026-11-09",
      valueMinor: null,
      contributors: 2,
      coverage: "missing",
      observationCoverage: "partial",
    })
    await assert.rejects(
      async () => await netSalesRows(db, viewer, { snapshotId: series.snapshotId, limit: 1 }, world.clock.now),
      {
        code: "DETAIL_FORBIDDEN",
      },
    )
    await assert.rejects(
      async () => await netSalesSeries(db, viewer, { ...filter, locationId: world.s02 }, world.clock.now),
      {
        code: "LOCATION_UNAVAILABLE",
      },
    )
    assert.equal((await commitImport(db, owner, first.previewId, world.clock.now)).batchId, receipt.batchId)
  } finally {
    db.close()
  }
})
