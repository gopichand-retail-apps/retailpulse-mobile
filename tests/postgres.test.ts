import assert from "node:assert/strict"
import { createHash, randomUUID } from "node:crypto"
import { once } from "node:events"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose"
import { createApi } from "../server/http.ts"
import { issuerAuthenticator, issuerVerifier, linkStaff } from "../server/identity/issuer.ts"
import { commitImport, previewImport } from "../server/ingest/imports.ts"
import { PostgresStore } from "../server/postgres.ts"
import { migratePostgres } from "../server/postgres-migrate.ts"
import { netSalesRows, netSalesSeries } from "../server/reporting/net-sales.ts"
import { transferSqlite } from "../tools/postgres-transfer.ts"
import { createWorld, exportOf, fixtureS01 } from "./support/world.ts"

const url = process.env.RETAILPULSE_PG_TEST_URL
const filter = { fromLocal: "2026-11-02", toLocalExclusive: "2026-11-12", currency: "USD" }
const digest = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex")

test("PostgreSQL preserves reporting, concurrency, scoped access and SQLite recovery", {
  skip: !url,
}, async (t) => {
  assert.ok(url)
  const world = await createWorld()
  t.after(() => world.close())
  const pg = new PostgresStore(url, { local: true, max: 4 })
  const second = new PostgresStore(url, { local: true, max: 2 })
  t.after(async () => {
    await pg.close()
    await second.close()
  })
  const time = world.clock.now
  const input = { sourceId: world.sourceId, locationId: world.s01, includesReturns: true }
  const report = { ...filter, locationId: world.s01 }
  const prior = await previewImport(
    world.db,
    world.owner,
    {
      ...input,
      csv: fixtureS01,
      coverageFrom: filter.fromLocal,
      coverageToExclusive: "2026-11-07",
      completeCoverage: true,
    },
    time,
  )
  const saved = await commitImport(world.db, world.owner, prior.previewId, time)
  const duplicate = await previewImport(
    world.db,
    world.owner,
    {
      ...input,
      csv: fixtureS01,
      coverageFrom: filter.fromLocal,
      coverageToExclusive: "2026-11-07",
      completeCoverage: true,
    },
    time,
  )
  await commitImport(world.db, world.owner, duplicate.previewId, time)
  const historic = await netSalesSeries(world.db, world.manager, report, time)
  const firstPage = await netSalesRows(
    world.db,
    world.manager,
    { snapshotId: historic.snapshotId, limit: 1 },
    time,
  )
  assert.ok(firstPage.nextCursor)
  const page = { snapshotId: historic.snapshotId, cursor: firstPage.nextCursor, limit: 50 }
  const expectedRows = await netSalesRows(world.db, world.manager, page, time)
  const corrected = await previewImport(
    world.db,
    world.owner,
    {
      ...input,
      csv: exportOf("D1001,2,L1,sale,S01,2026-11-02,SKU-TEA-01,USD,2700,net_ex_tax,,"),
    },
    time,
  )
  assert.equal(corrected.counts.correction, 1)
  await commitImport(world.db, world.owner, corrected.previewId, time)
  world.db.prepare("DELETE FROM import_preview WHERE id = ?").run(duplicate.previewId)

  await migratePostgres(pg)
  const migrated = await transferSqlite(world.file.path, pg)
  assert.equal(migrated.tables.sales_fact?.count, 7)
  assert.equal(migrated.tables.import_receipt_alias?.count, 1)
  assert.deepEqual(
    migrated.totals.map(({ currency, minor }) => [currency, minor]),
    [
      ["CAD", 4200],
      ["USD", 7749],
    ],
  )
  assert.equal(
    digest(await second.transaction((db) => netSalesRows(db, world.manager, page, time))),
    digest(expectedRows),
  )
  assert.equal(
    await second.transaction(
      async (db) => (await commitImport(db, world.owner, duplicate.previewId, time)).batchId,
    ),
    saved.batchId,
  )
  await assert.rejects(transferSqlite(world.file.path, pg), /empty/)
  t.diagnostic(JSON.stringify({ historicalPageSha256: digest(expectedRows), migration: migrated }))

  const first = await pg.transaction((db) =>
    previewImport(
      db,
      world.owner,
      {
        ...input,
        csv: exportOf(
          "O1,1,L1,sale,S01,2026-11-09,00042,USD,500,net_ex_tax,,",
          "O2,1,L1,return,S01,2026-11-09,00042,USD,-500,net_ex_tax,O1,L1",
        ),
        completeCoverage: true,
        coverageFrom: "2026-11-09",
        coverageToExclusive: "2026-11-10",
      },
      time,
    ),
  )
  const replayResults = await Promise.all(
    [pg, second].map((store) =>
      store.transaction(async (db) => ({
        pid: (await db.rows<{ pid: number }>("SELECT pg_backend_pid() AS pid"))[0]?.pid,
        receipt: await commitImport(db, world.owner, first.previewId, time),
      })),
    ),
  )
  assert.notEqual(replayResults[0]?.pid, replayResults[1]?.pid)
  assert.deepEqual(replayResults.map((item) => item.receipt.replayed).sort(), [false, true])
  assert.equal(replayResults[0]?.receipt.batchId, replayResults[1]?.receipt.batchId)
  const incomplete = await second.transaction((db) =>
    previewImport(
      db,
      world.owner,
      {
        ...input,
        csv: exportOf(
          "I1,1,L1,sale,S01,2026-11-10,00042,USD,500,net_ex_tax,,",
          "I2,1,L1,return,S01,2026-11-10,00042,USD,-500,net_ex_tax,I1,L1",
        ),
        completeCoverage: false,
      },
      time,
    ),
  )
  await pg.transaction((db) => commitImport(db, world.owner, incomplete.previewId, time))
  const fail = await pg.transaction((db) =>
    previewImport(
      db,
      world.owner,
      {
        ...input,
        csv: exportOf("O1,2,L1,sale,S01,2026-11-09,00042,USD,800,net_ex_tax,,"),
      },
      time,
    ),
  )
  await pg.transaction((db) =>
    db.run("UPDATE import_preview SET expected_json = '[]' WHERE id = ?", [fail.previewId]),
  )
  await assert.rejects(
    pg.transaction((db) => commitImport(db, world.owner, fail.previewId, time)),
    {
      code: "RECONCILIATION_FAILED",
    },
  )
  const durable = await second.transaction((db) =>
    db.rows(
      "SELECT document_ref, net_minor FROM sales_fact WHERE business_date = '2026-11-09' AND superseded_revision IS NULL ORDER BY document_ref",
    ),
  )
  assert.deepEqual(durable, [
    { document_ref: "O1", net_minor: 500 },
    { document_ref: "O2", net_minor: -500 },
  ])

  const issuer = "https://parity.supabase.co/auth/v1"
  const { privateKey, publicKey } = await generateKeyPair("ES256")
  const verify = issuerVerifier(
    issuer,
    createLocalJWKSet({ keys: [{ ...(await exportJWK(publicKey)), kid: "parity" }] }),
  )
  const runtimeUrl = process.env.RETAILPULSE_PG_TEST_RUNTIME_URL
  const runtime = runtimeUrl ? new PostgresStore(runtimeUrl, { local: true }) : second
  if (runtimeUrl) {
    await pg.transaction((db) =>
      db.exec(
        readFileSync(new URL("../deploy/postgres-roles.sql", import.meta.url), "utf8").replace(
          /^BEGIN;|^COMMIT;/gm,
          "",
        ),
      ),
    )
    t.after(() => runtime.close())
    await assert.rejects(
      runtime.transaction((db) => db.exec("DELETE FROM staff_identity")),
      { code: "42501" },
    )
  }
  const api = createApi(runtime, { authenticate: issuerAuthenticator(issuer, verify), clock: time })
  api.listen(0, "127.0.0.1")
  await once(api, "listening")
  t.after(() => api.close())
  const address = api.address()
  assert.ok(address && typeof address !== "string")
  const token = (sub: string, expires = 3600, aud = "authenticated") =>
    new SignJWT({
      role: "authenticated",
      is_anonymous: false,
      session_id: randomUUID(),
      email: "owner@retailpulse.test",
      user_metadata: { role: "owner" },
    })
      .setProtectedHeader({ alg: "ES256", kid: "parity" })
      .setIssuer(issuer)
      .setSubject(sub)
      .setAudience(aud)
      .setIssuedAt(Math.floor(time().getTime() / 1000))
      .setExpirationTime(Math.floor(time().getTime() / 1000) + expires)
      .sign(privateKey)
  const send = async (path: string, auth: string, method = "GET") => {
    const response = await fetch(`http://127.0.0.1:${address.port}${path}`, {
      method,
      headers: { authorization: `Bearer ${auth}` },
    })
    return { status: response.status, json: (await response.json()) as Awaited<ReturnType<typeof netSalesSeries>> }
  }
  const managerSub = randomUUID()
  const viewerSub = randomUUID()
  const ownerSub = randomUUID()
  await pg.transaction(async (db) => {
    await linkStaff(db, issuer, managerSub, world.manager.personId, time)
    await linkStaff(db, issuer, viewerSub, world.viewer.personId, time)
    await linkStaff(db, issuer, ownerSub, world.owner.personId, time)
  })
  const manager = await token(managerSub)
  const viewer = await token(viewerSub)
  const owner = await token(ownerSub)
  const route = `/v1/reports/net_sales/series?${new URLSearchParams(report).toString()}`
  const managerReport = await send(route, manager)
  assert.equal(managerReport.status, 200)
  assert.equal(managerReport.json.revision, 4)
  assert.equal(managerReport.json.currencies.length, 1)
  const [usd] = managerReport.json.currencies
  assert.ok(usd)
  assert.equal(usd.currency, "USD")
  assert.deepEqual(
    usd.points
      .slice(-3)
      .map((p: Record<string, unknown>) => [p.valueMinor, p.contributors, p.observationCoverage]),
    [
      [0, 2, "complete"],
      [null, 2, "partial"],
      [null, 0, "missing"],
    ],
  )
  const aggregate = await send(route, viewer)
  assert.equal(aggregate.status, 200)
  assert.deepEqual(aggregate.json.currencies, managerReport.json.currencies)
  assert.equal(aggregate.json.detailAllowed, false)
  assert.equal(
    (await send(`/v1/reports/net_sales/rows?snapshotId=${aggregate.json.snapshotId}`, viewer)).status,
    403,
  )
  assert.equal((await send("/v1/scope", await token(randomUUID()))).status, 403)
  assert.equal((await send("/v1/scope", await token(managerSub, -1))).status, 401)
  assert.equal((await send("/v1/scope", await token(managerSub, 60, "other"))).status, 401)
  assert.equal((await send("/v1/sessions", owner, "POST")).status, 404)
  const load = exportOf(
    ...Array.from({ length: 5000 }, (_, i) => `LOAD${i},1,L1,sale,S01,2026-11-20,00042,USD,17,net_ex_tax,,`),
  )
  const started = performance.now()
  const cpu = process.cpuUsage()
  const large = await runtime.transaction((db) => previewImport(db, world.owner, { ...input, csv: load }, time))
  const previewMs = Math.round(performance.now() - started)
  const largeReceipt = await runtime.transaction((db) => commitImport(db, world.owner, large.previewId, time))
  const totalMs = Math.round(performance.now() - started)
  const cpuUsed = process.cpuUsage(cpu)
  assert.deepEqual(largeReceipt.totals, [{ currency: "USD", lines: 5000, netMinor: 85000 }])
  const [dbMeasurement] = await pg.transaction((db) =>
    db.rows(
      "SELECT sum(pg_total_relation_size(oid)) AS bytes FROM pg_class WHERE relnamespace = 'retailpulse'::regnamespace AND relkind = 'r'",
    ),
  )
  t.diagnostic(
    JSON.stringify({
      rows: 5000,
      previewMs,
      totalMs,
      nodeCpuMs: Math.round((cpuUsed.user + cpuUsed.system) / 1000),
      dbMeasurement,
    }),
  )
  await pg.transaction((db) =>
    db.run("UPDATE staff_identity SET revoked_at = ? WHERE subject IN (?, ?)", [
      time().toISOString(),
      managerSub,
      ownerSub,
    ]),
  )
  assert.equal((await send(route, manager)).status, 403)
  assert.equal((await send(`/v1/imports/previews/${first.previewId}/commit`, owner, "POST")).status, 403)
})
