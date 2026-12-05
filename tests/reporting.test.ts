import assert from "node:assert/strict"
import { createHash, randomUUID } from "node:crypto"
import { afterEach, beforeEach, describe, test } from "node:test"
import { openDatabase } from "../server/db.ts"
import { Failure } from "../server/failure.ts"
import { revokeGrant } from "../server/identity/directory.ts"
import { commitImport, previewImport } from "../server/ingest/imports.ts"
import { migrate } from "../server/migrate.ts"
import { netSalesRows, netSalesSeries } from "../server/reporting/net-sales.ts"
import { createWorld, exportOf, fixtureS01, type World } from "./support/world.ts"

const fails = (status: number, code: string) => (error: unknown) =>
  error instanceof Failure && error.status === status && error.code === code

async function importS01(
  world: World,
  csv = fixtureS01,
  coverage?: { coverageFrom: string; coverageToExclusive: string },
) {
  const preview = await previewImport(
    world.db,
    world.owner,
    {
      sourceId: world.sourceId,
      locationId: world.s01,
      csv,
      includesReturns: true,
      completeCoverage: true,
      ...(coverage ?? { coverageFrom: "2026-11-02", coverageToExclusive: "2026-11-07" }),
    },
    world.clock.now,
  )
  return { preview, receipt: await commitImport(world.db, world.owner, preview.previewId, world.clock.now) }
}

const usdPoints = (series: Awaited<ReturnType<typeof netSalesSeries>>) =>
  series.currencies
    .find((entry) => entry.currency === "USD")
    ?.points.map((point) => [point.start, point.valueMinor])

describe("net merchandise sales from an imported export", () => {
  let world: World
  beforeEach(async () => {
    world = await createWorld()
  })
  afterEach(() => world.close())

  test("preview classifies accepted, duplicate and rejected rows with per-currency totals", async () => {
    const preview = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        csv: fixtureS01,
        includesReturns: true,
        coverageFrom: "2026-11-02",
        coverageToExclusive: "2026-11-07",
      },
      world.clock.now,
    )
    assert.equal(preview.counts.accepted, 6)
    assert.equal(preview.counts.duplicate, 1)
    assert.equal(preview.counts.correction, 0)
    assert.equal(preview.counts.rejected, 2)
    assert.deepEqual(preview.totals, [
      { currency: "CAD", lines: 1, netMinor: 4200 },
      { currency: "USD", lines: 5, netMinor: 6049 },
    ])
    assert.deepEqual(preview.rejections, [
      { rowNumber: 9, reason: "incompatible_basis", field: "amount_basis" },
      { rowNumber: 10, reason: "unmapped_original", field: "original_line_id" },
    ])
    assert.match(preview.fileSha256, /^[0-9a-f]{64}$/)
    const before = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-07" },
      world.clock.now,
    )
    assert.equal(before.completeness, "missing", "a preview must not change the visible report")
  })

  test("reconciles the hand-calculated fixture: verified zero days, currency separation and totals", async () => {
    const { receipt } = await importS01(world)
    assert.equal(receipt.revision, 1)
    assert.equal(receipt.replayed, false)
    const series = await netSalesSeries(
      world.db,
      world.manager,
      { locationId: world.s01, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-06" },
      world.clock.now,
    )
    assert.equal(series.completeness, "complete")
    assert.equal(series.formulaVersion, 1)
    assert.deepEqual(usdPoints(series), [
      ["2026-11-02", 3500],
      ["2026-11-03", 1799],
      ["2026-11-04", 0],
      ["2026-11-05", 750],
    ])
    const usd = series.currencies.find((entry) => entry.currency === "USD")
    const cad = series.currencies.find((entry) => entry.currency === "CAD")
    assert.equal(usd?.totalMinor, 6049)
    assert.equal(usd?.contributors, 5)
    assert.equal(cad?.totalMinor, 4200)
    assert.equal(cad?.contributors, 1)
    assert.deepEqual(
      series.currencies.map((entry) => entry.currency),
      ["USD", "CAD"],
    )
  })

  test("uncovered days are missing, not zero, and withhold the period total", async () => {
    await importS01(world)
    const series = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-01", toLocalExclusive: "2026-11-08" },
      world.clock.now,
    )
    assert.equal(series.completeness, "partial")
    assert.deepEqual(series.coverage, { completeDays: 4, partialDays: 0, missingDays: 3 })
    const usd = series.currencies.find((entry) => entry.currency === "USD")
    assert.equal(usd?.totalMinor, null)
    assert.deepEqual(usd?.points[0], {
      start: "2026-11-01",
      coverage: "missing",
      observationCoverage: "missing",
      valueMinor: null,
      contributors: 0,
    })
    assert.deepEqual(usd?.points[3], {
      start: "2026-11-04",
      coverage: "complete",
      observationCoverage: "complete",
      valueMinor: 0,
      contributors: 0,
    })
    assert.deepEqual(usd?.points[5], {
      start: "2026-11-06",
      coverage: "missing",
      observationCoverage: "missing",
      valueMinor: null,
      contributors: 0,
    })
  })

  test("a sale of 1000 and its return of -200 net to 800 in the same currency", async () => {
    await importS01(
      world,
      exportOf(
        "A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,",
        "B1,1,L1,return,S01,2026-11-20,SKU-A,USD,-200,net_ex_tax,A1,L1",
        "A2,1,L1,sale,S01,2026-11-20,SKU-A,EUR,300,net_ex_tax,,",
      ),
      { coverageFrom: "2026-11-20", coverageToExclusive: "2026-11-21" },
    )
    const series = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-20", toLocalExclusive: "2026-11-21" },
      world.clock.now,
    )
    assert.deepEqual(
      series.currencies.map((entry) => [entry.currency, entry.totalMinor]),
      [
        ["USD", 800],
        ["EUR", 300],
      ],
    )
  })

  test("a covered export without returns is partial and says so", async () => {
    const preview = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        csv: exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,"),
        includesReturns: false,
      },
      world.clock.now,
    )
    assert.deepEqual([preview.coverageFrom, preview.coverageToExclusive], ["2026-11-20", "2026-11-21"])
    await commitImport(world.db, world.owner, preview.previewId, world.clock.now)
    const series = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-20", toLocalExclusive: "2026-11-21" },
      world.clock.now,
    )
    assert.equal(series.completeness, "partial")
    assert.deepEqual(series.currencies[0]?.points[0], {
      start: "2026-11-20",
      coverage: "partial",
      observationCoverage: "partial",
      valueMinor: 1000,
      contributors: 1,
    })
  })

  test("offsetting facts are evidence even when the final net is unknown", async () => {
    const partial = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        includesReturns: true,
        csv: exportOf(
          "A1,1,L1,sale,S01,2026-11-02,SKU-A,USD,500,net_ex_tax,,",
          "R1,1,L1,return,S01,2026-11-02,SKU-A,USD,-500,net_ex_tax,A1,L1",
          "A3,1,L1,sale,S01,2026-11-06,SKU-A,USD,125,net_ex_tax,,",
        ),
      },
      world.clock.now,
    )
    const receipt = await commitImport(world.db, world.owner, partial.previewId, world.clock.now)
    assert.deepEqual(receipt.totals, [{ currency: "USD", lines: 3, netMinor: 125 }])
    await importS01(
      world,
      exportOf(
        "A2,1,L1,sale,S01,2026-11-03,SKU-A,USD,500,net_ex_tax,,",
        "R2,1,L1,return,S01,2026-11-03,SKU-A,USD,-500,net_ex_tax,A2,L1",
      ),
      { coverageFrom: "2026-11-03", coverageToExclusive: "2026-11-05" },
    )
    const report = async (fromLocal: string, toLocalExclusive: string) =>
      await netSalesSeries(
        world.db,
        world.manager,
        { locationId: world.s01, fromLocal, toLocalExclusive, currency: "USD" },
        world.clock.now,
      )
    const all = await report("2026-11-02", "2026-11-07")
    assert.deepEqual(all.coverage, { completeDays: 2, partialDays: 2, missingDays: 1 })
    const usd = all.currencies[0]
    assert.deepEqual(
      usd?.points.map(({ coverage, observationCoverage, valueMinor, contributors }) => [
        coverage,
        observationCoverage,
        valueMinor,
        contributors,
      ]),
      [
        ["missing", "partial", null, 2],
        ["complete", "complete", 0, 2],
        ["complete", "complete", 0, 0],
        ["missing", "missing", null, 0],
        ["partial", "partial", 125, 1],
      ],
    )
    assert.equal(usd?.totalMinor, null)
    const offsetting = await report("2026-11-02", "2026-11-03")
    assert.equal(offsetting.currencies[0]?.totalMinor, null)
    assert.equal((await report("2026-11-03", "2026-11-05")).currencies[0]?.totalMinor, 0)
    assert.equal((await report("2026-11-06", "2026-11-07")).currencies[0]?.totalMinor, 125)
    const reopened = openDatabase(world.file.path)
    try {
      const rows = await netSalesRows(
        reopened,
        world.manager,
        { snapshotId: offsetting.snapshotId },
        world.clock.now,
      )
      assert.deepEqual(
        rows.rows.map((row) => [row.kind, row.netMinor, row.originalDocumentRef]),
        [
          ["sale", 500, null],
          ["return", -500, "A1"],
        ],
      )
    } finally {
      reopened.close()
    }
  })

  test("freshness keeps each source's import time and bounds across covered days and gaps", async () => {
    await importS01(world, exportOf("A1,1,L1,sale,S01,2026-11-02,SKU-A,USD,500,net_ex_tax,,"), {
      coverageFrom: "2026-11-02",
      coverageToExclusive: "2026-11-03",
    })
    world.clock.advance(60_000)
    const secondSourceId = randomUUID()
    const secondSourceTime = world.clock.now().toISOString()
    world.db
      .prepare(
        "INSERT INTO data_source (id, business_id, kind, name, created_at) VALUES (?,?,'sales_export_v1',?,?)",
      )
      .run(secondSourceId, world.owner.businessId, "Second export", secondSourceTime)
    const secondSource = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: secondSourceId,
        locationId: world.s01,
        includesReturns: true,
        completeCoverage: true,
        coverageFrom: "2026-11-12",
        coverageToExclusive: "2026-11-13",
        csv: exportOf("B1,1,L1,sale,S01,2026-11-12,SKU-A,USD,250,net_ex_tax,,"),
      },
      world.clock.now,
    )
    await commitImport(world.db, world.owner, secondSource.previewId, world.clock.now)
    world.clock.advance(60_000)
    const latest = world.clock.now().toISOString()
    await importS01(world, exportOf("A2,1,L1,sale,S01,2026-11-09,SKU-A,USD,900,net_ex_tax,,"), {
      coverageFrom: "2026-11-09",
      coverageToExclusive: "2026-11-10",
    })

    const days = [
      ["2026-11-02", "2026-11-03", "complete", 500],
      ["2026-11-05", "2026-11-06", "missing", null],
      ["2026-11-09", "2026-11-10", "complete", 900],
      ["2026-11-12", "2026-11-13", "complete", 250],
      ["2026-11-14", "2026-11-15", "missing", null],
    ] as const
    for (const [fromLocal, toLocalExclusive, completeness, total] of days) {
      const report = await netSalesSeries(
        world.db,
        world.viewer,
        { locationId: world.s01, fromLocal, toLocalExclusive },
        world.clock.now,
      )
      assert.deepEqual(
        [report.fromLocal, report.toLocalExclusive, report.completeness],
        [fromLocal, toLocalExclusive, completeness],
      )
      assert.equal(report.currencies[0]?.totalMinor, total)
      assert.deepEqual(report.sourceWatermarks, [
        {
          sourceId: world.sourceId,
          sourceName: "Register export",
          coveredFrom: "2026-11-02",
          coveredToExclusive: "2026-11-10",
          lastIngestAt: latest,
        },
        {
          sourceId: secondSourceId,
          sourceName: "Second export",
          coveredFrom: "2026-11-12",
          coveredToExclusive: "2026-11-13",
          lastIngestAt: secondSourceTime,
        },
      ])
    }
  })

  test("re-importing the same file is a no-op that returns the original receipt", async () => {
    const first = await importS01(world)
    const again = await importS01(world)
    assert.equal(again.preview.alreadyImportedBatchId, first.receipt.batchId)
    assert.equal(again.preview.counts.accepted, 0)
    assert.equal(again.receipt.batchId, first.receipt.batchId)
    assert.equal(again.receipt.replayed, true)
    const facts = world.db.prepare("SELECT count(*) AS n FROM sales_fact").get() as { n: number }
    assert.equal(facts.n, 6)
    const business = world.db.prepare("SELECT current_revision AS r FROM business").get() as { r: number }
    assert.equal(business.r, 1)
    assert.deepEqual(await commitImport(world.db, world.owner, first.preview.previewId, world.clock.now), {
      ...first.receipt,
      replayed: true,
    })
  })

  test("a sparse export leaves an empty Tuesday unknown and changed declarations cannot replay", async () => {
    const input = {
      sourceId: world.sourceId,
      locationId: world.s01,
      csv: exportOf(
        "MON,1,L1,sale,S01,2026-11-02,SKU-A,USD,1000,net_ex_tax,,",
        "WED,1,L1,sale,S01,2026-11-04,SKU-A,USD,3000,net_ex_tax,,",
      ),
      includesReturns: true,
    }
    const coverage = { coverageFrom: "2026-11-02", coverageToExclusive: "2026-11-05" }
    const sparse = await previewImport(world.db, world.owner, input, world.clock.now)
    const original = await commitImport(world.db, world.owner, sparse.previewId, world.clock.now)
    const series = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: coverage.coverageFrom, toLocalExclusive: coverage.coverageToExclusive },
      world.clock.now,
    )
    assert.deepEqual(usdPoints(series), [
      ["2026-11-02", 1000],
      ["2026-11-03", null],
      ["2026-11-04", 3000],
    ])
    assert.equal(series.currencies[0]?.totalMinor, null)
    await assert.rejects(
      async () =>
        await previewImport(
          world.db,
          world.owner,
          { ...input, ...coverage, completeCoverage: true },
          world.clock.now,
        ),
      fails(409, "IMPORT_DECLARATION_CONFLICT"),
    )
    const identical = await previewImport(world.db, world.owner, input, world.clock.now)
    assert.equal(
      (await commitImport(world.db, world.owner, identical.previewId, world.clock.now)).batchId,
      original.batchId,
    )
    const transportVariant = await previewImport(
      world.db,
      world.owner,
      { ...input, csv: `\uFEFF${input.csv.replaceAll("\n", "\r\n")}` },
      world.clock.now,
    )
    assert.equal(transportVariant.fileSha256, sparse.fileSha256)
    assert.equal(
      (await commitImport(world.db, world.owner, transportVariant.previewId, world.clock.now)).batchId,
      original.batchId,
    )
    for (const changed of [{ includesReturns: false }, { ...coverage, coverageToExclusive: "2026-11-06" }]) {
      await assert.rejects(
        async () => await previewImport(world.db, world.owner, { ...input, ...changed }, world.clock.now),
        fails(409, "IMPORT_DECLARATION_CONFLICT"),
      )
    }
    assert.equal(world.db.prepare("SELECT count(*) AS n FROM sales_fact").get()?.n, 2)
  })

  test("unlocatable rejections withhold all zeros, and outside dates do not block the declared window", async () => {
    const coverage = { coverageFrom: "2026-11-02", coverageToExclusive: "2026-11-05" }
    const series = async () =>
      await netSalesSeries(
        world.db,
        world.owner,
        {
          locationId: world.s01,
          fromLocal: coverage.coverageFrom,
          toLocalExclusive: coverage.coverageToExclusive,
        },
        world.clock.now,
      )
    await importS01(world, exportOf("D1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,"), coverage)
    assert.equal((await series()).coverage.completeDays, 3)
    await importS01(world, exportOf("missing,columns"), coverage)
    assert.equal((await series()).coverage.missingDays, 3)
    await importS01(world, exportOf(), coverage)
    assert.equal((await series()).coverage.completeDays, 3)
  })

  test("an incomplete extract cannot turn a zero-valued fact or absent currency into verified zero", async () => {
    const preview = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        includesReturns: false,
        csv: exportOf("ZERO,1,L1,sale,S01,2026-11-02,SKU-A,USD,0,net_ex_tax,,"),
      },
      world.clock.now,
    )
    await commitImport(world.db, world.owner, preview.previewId, world.clock.now)
    const series = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-03" },
      world.clock.now,
    )
    assert.deepEqual(usdPoints(series), [["2026-11-02", null]])
    assert.equal(series.currencies[0]?.contributors, 1)
    const euro = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-03", currency: "EUR" },
      world.clock.now,
    )
    assert.equal(euro.currencies[0]?.points[0]?.valueMinor, null)
  })

  test("schema 2 preserves legacy facts and raw file replay without inferring a completeness declaration", async () => {
    const csv = fixtureS01.replace(/\r?\n/g, "\r\n")
    const input = {
      sourceId: world.sourceId,
      locationId: world.s01,
      includesReturns: true,
      csv,
      coverageFrom: "2026-11-02",
      coverageToExclusive: "2026-11-07",
    }
    const preview = await previewImport(world.db, world.owner, input, world.clock.now)
    const batch = await commitImport(world.db, world.owner, preview.previewId, world.clock.now)
    const pending = await previewImport(world.db, world.owner, { ...input, csv: `${csv}\n` }, world.clock.now)
    const rawHash = createHash("sha256").update(csv).digest("hex")
    world.db.prepare("UPDATE import_batch SET file_sha256 = ?").run(rawHash)
    world.db.exec(`
      ALTER TABLE import_preview DROP COLUMN raw_file_sha256;
      ALTER TABLE import_preview DROP COLUMN blocked_days_json;
      ALTER TABLE import_preview DROP COLUMN complete_coverage;
      ALTER TABLE import_batch DROP COLUMN blocked_days_json;
      ALTER TABLE import_batch DROP COLUMN complete_coverage;
      DROP TABLE staff_identity;
      DROP TABLE import_receipt_alias;
      DELETE FROM schema_migrations WHERE version >= 2;
    `)
    assert.equal(migrate(world.db, world.clock.now), 4)
    await assert.rejects(
      async () => await commitImport(world.db, world.owner, pending.previewId, world.clock.now),
      fails(409, "PREVIEW_STALE"),
    )
    const same = await previewImport(world.db, world.owner, input, world.clock.now)
    const replay = await commitImport(world.db, world.owner, same.previewId, world.clock.now)
    assert.equal(replay.batchId, batch.batchId)
    assert.equal(replay.fileSha256, same.fileSha256)
    const stored = world.db
      .prepare("SELECT currency, count(*) AS n, sum(net_minor) AS net FROM sales_fact GROUP BY currency")
      .all()
    assert.deepEqual(
      stored.map((row) => ({ ...row })),
      [
        { currency: "CAD", n: 1, net: 4200 },
        { currency: "USD", n: 5, net: 6049 },
      ],
    )
    const report = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: input.coverageFrom, toLocalExclusive: input.coverageToExclusive },
      world.clock.now,
    )
    assert.equal(report.revision, 1)
    assert.equal(report.coverage.completeDays, 0)
    assert.equal(report.currencies[0]?.points[2]?.valueMinor, null)
  })

  test("a later revision corrects a line while older snapshots keep their rows", async () => {
    await importS01(world)
    const before = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-05", toLocalExclusive: "2026-11-06" },
      world.clock.now,
    )
    const correction = await importS01(
      world,
      exportOf(
        "D1004,2,L1,sale,S01,2026-11-05,SKU-MUG-02,USD,800,net_ex_tax,,",
        "D1003,1,L1,sale,S01,2026-11-05,SKU-TEA-01,CAD,4200,net_ex_tax,,",
        "D1002,1,L1,sale,S01,2026-11-05,SKU-POT-03,USD,1,net_ex_tax,,",
        "D1001,0,L9,sale,S01,2026-11-05,SKU-POT-03,USD,1,net_ex_tax,,",
      ),
      { coverageFrom: "2026-11-05", coverageToExclusive: "2026-11-06" },
    )
    assert.deepEqual(correction.preview.counts, { accepted: 0, duplicate: 1, correction: 1, rejected: 2 })
    assert.deepEqual(correction.preview.rejections, [
      { rowNumber: 4, reason: "changed_payload", field: "row" },
      { rowNumber: 5, reason: "invalid_revision", field: "document_revision" },
    ])
    const after = await netSalesSeries(
      world.db,
      world.owner,
      { locationId: world.s01, fromLocal: "2026-11-05", toLocalExclusive: "2026-11-06" },
      world.clock.now,
    )
    assert.equal(after.revision, 2)
    assert.equal(after.currencies[0]?.totalMinor, 800)
    const oldRows = await netSalesRows(world.db, world.owner, { snapshotId: before.snapshotId }, world.clock.now)
    const newRows = await netSalesRows(world.db, world.owner, { snapshotId: after.snapshotId }, world.clock.now)
    const mug = (rows: typeof oldRows.rows) =>
      rows.filter((row) => row.documentRef === "D1004").map((r) => r.netMinor)
    assert.deepEqual(mug(oldRows.rows), [750])
    assert.deepEqual(mug(newRows.rows), [800])
    const day = { coverageFrom: "2026-11-05", coverageToExclusive: "2026-11-06" }
    const resent = await importS01(
      world,
      exportOf("D1004,1,L1,sale,S01,2026-11-05,SKU-MUG-02,USD,750,net_ex_tax,,"),
      day,
    )
    assert.deepEqual(resent.preview.counts, { accepted: 0, duplicate: 1, correction: 0, rejected: 0 })
    await importS01(world, exportOf("D7000,2,L1,sale,S01,2026-11-05,SKU-A,USD,5,net_ex_tax,,"), day)
    const stale = await importS01(world, exportOf("D7000,1,L1,sale,S01,2026-11-05,SKU-A,USD,5,net_ex_tax,,"), day)
    assert.deepEqual(stale.preview.rejections, [
      { rowNumber: 2, reason: "stale_revision", field: "document_revision" },
    ])
  })

  test("rows outside the declared coverage are rejected and coverage is bounded", async () => {
    const preview = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        csv: exportOf("A1,1,L1,sale,S01,2026-11-25,SKU-A,USD,10,net_ex_tax,,"),
        includesReturns: true,
        coverageFrom: "2026-11-20",
        coverageToExclusive: "2026-11-21",
      },
      world.clock.now,
    )
    assert.deepEqual(preview.rejections, [{ rowNumber: 2, reason: "outside_coverage", field: "business_date" }])
    const input = {
      sourceId: world.sourceId,
      locationId: world.s01,
      csv: exportOf(),
      includesReturns: true,
    }
    await assert.rejects(
      async () => await previewImport(world.db, world.owner, input, world.clock.now),
      fails(422, "COVERAGE_REQUIRED"),
    )
    await assert.rejects(
      async () =>
        await previewImport(
          world.db,
          world.owner,
          { ...input, coverageFrom: "2026-01-01", coverageToExclusive: "2026-06-01" },
          world.clock.now,
        ),
      fails(422, "COVERAGE_INVALID"),
    )
  })

  test("a commit whose facts do not reconcile rolls back and keeps the last snapshot", async () => {
    await importS01(world)
    const preview = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        csv: exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,"),
        includesReturns: true,
      },
      world.clock.now,
    )
    world.db
      .prepare("UPDATE import_preview SET expected_json=? WHERE id=?")
      .run(JSON.stringify([{ currency: "USD", lines: 1, netMinor: 999 }]), preview.previewId)
    await assert.rejects(
      async () => await commitImport(world.db, world.owner, preview.previewId, world.clock.now),
      fails(500, "RECONCILIATION_FAILED"),
    )
    const state = world.db
      .prepare("SELECT (SELECT current_revision FROM business) AS r, (SELECT count(*) FROM sales_fact) AS n")
      .get() as { r: number; n: number }
    assert.deepEqual({ ...state }, { r: 1, n: 6 })
    const audit = world.db
      .prepare("SELECT result FROM audit_event WHERE action='import.commit' ORDER BY id DESC LIMIT 1")
      .get() as { result: string }
    assert.equal(audit.result, "reconciliation_failed")
  })

  test("a preview overtaken by another commit is refused as stale", async () => {
    const csv = exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,")
    const make = async (text: string) =>
      await previewImport(
        world.db,
        world.owner,
        { sourceId: world.sourceId, locationId: world.s01, csv: text, includesReturns: true },
        world.clock.now,
      )
    const first = await make(csv)
    const second = await make(`${csv}\n`)
    await commitImport(world.db, world.owner, first.previewId, world.clock.now)
    await assert.rejects(
      async () => await commitImport(world.db, world.owner, second.previewId, world.clock.now),
      fails(409, "PREVIEW_STALE"),
    )
  })

  test("previews expire", async () => {
    const preview = await previewImport(
      world.db,
      world.owner,
      { sourceId: world.sourceId, locationId: world.s01, csv: fixtureS01, includesReturns: true },
      world.clock.now,
    )
    world.clock.advance(16 * 60 * 1000)
    await assert.rejects(
      async () => await commitImport(world.db, world.owner, preview.previewId, world.clock.now),
      fails(410, "PREVIEW_EXPIRED"),
    )
  })

  test("refuses conflicting lines, cross-location corrections and cross-currency returns", async () => {
    await importS01(world)
    const inS01 = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s01,
        csv: exportOf(
          "N1,1,L1,sale,S01,2026-11-04,SKU-A,USD,10,net_ex_tax,,",
          "N1,1,L1,sale,S01,2026-11-04,SKU-A,USD,11,net_ex_tax,,",
          "N1,2,L1,sale,S01,2026-11-04,SKU-A,USD,12,net_ex_tax,,",
          "R3001,1,L1,return,S01,2026-11-04,SKU-TEA-01,EUR,-10,net_ex_tax,D1001,L1",
          "R3002,1,L1,return,S01,2026-11-04,SKU-TEA-01,USD,-10,net_ex_tax,R2001,L1",
        ),
        includesReturns: true,
      },
      world.clock.now,
    )
    assert.deepEqual(inS01.rejections, [
      { rowNumber: 3, reason: "duplicate_conflict", field: "row" },
      { rowNumber: 4, reason: "duplicate_conflict", field: "document_revision" },
      { rowNumber: 5, reason: "invalid_currency", field: "currency" },
      { rowNumber: 6, reason: "unmapped_original", field: "original_line_id" },
    ])
    const moved = await previewImport(
      world.db,
      world.owner,
      {
        sourceId: world.sourceId,
        locationId: world.s02,
        csv: exportOf("D1001,2,L2,sale,S02,2026-11-02,SKU-MUG-02,USD,2500,net_ex_tax,,"),
        includesReturns: true,
      },
      world.clock.now,
    )
    assert.deepEqual(moved.rejections, [{ rowNumber: 2, reason: "location_mismatch", field: "location_code" }])
  })
})

describe("scoped reporting reads", () => {
  let world: World
  beforeEach(async () => {
    world = await createWorld()
    await importS01(world)
  })
  afterEach(() => world.close())

  const s01Query = (w: World) => ({ locationId: w.s01, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-06" })

  test("only owners import", async () => {
    const input = { sourceId: world.sourceId, locationId: world.s01, csv: fixtureS01, includesReturns: true }
    await assert.rejects(
      async () => await previewImport(world.db, world.manager, input, world.clock.now),
      fails(403, "ROLE_FORBIDDEN"),
    )
    await assert.rejects(
      async () => await commitImport(world.db, world.viewer, "x", world.clock.now),
      fails(403, "ROLE_FORBIDDEN"),
    )
  })

  test("a location manager cannot read an unassigned location", async () => {
    await assert.rejects(
      async () =>
        await netSalesSeries(
          world.db,
          world.manager,
          { locationId: world.s02, fromLocal: "2026-11-02", toLocalExclusive: "2026-11-03" },
          world.clock.now,
        ),
      fails(404, "LOCATION_UNAVAILABLE"),
    )
  })

  test("a restricted viewer reads aggregates but never contributing rows", async () => {
    const series = await netSalesSeries(world.db, world.viewer, s01Query(world), world.clock.now)
    assert.equal(series.detailAllowed, false)
    assert.equal(series.currencies[0]?.totalMinor, 6049)
    await assert.rejects(
      async () => await netSalesRows(world.db, world.viewer, { snapshotId: series.snapshotId }, world.clock.now),
      fails(403, "DETAIL_FORBIDDEN"),
    )
  })

  test("drill-down pages through exactly the snapshot's contributing rows", async () => {
    const series = await netSalesSeries(
      world.db,
      world.manager,
      { ...s01Query(world), currency: "USD" },
      world.clock.now,
    )
    assert.deepEqual(
      series.currencies.map((entry) => entry.currency),
      ["USD"],
    )
    const first = await netSalesRows(
      world.db,
      world.manager,
      { snapshotId: series.snapshotId, limit: 2 },
      world.clock.now,
    )
    assert.deepEqual(
      first.rows.map((row) => `${row.documentRef}/${row.lineRef}`),
      ["D1001/L1", "D1001/L2"],
    )
    assert.ok(first.nextCursor)
    const second = await netSalesRows(
      world.db,
      world.manager,
      { snapshotId: series.snapshotId, cursor: first.nextCursor, limit: 10 },
      world.clock.now,
    )
    assert.deepEqual(
      second.rows.map((row) => [row.documentRef, row.netMinor]),
      [
        ["R2001", -200],
        ["D1002", 1999],
        ["D1004", 750],
      ],
    )
    assert.equal(second.nextCursor, null)
    assert.equal(second.rows[0]?.originalDocumentRef, "D1001")
  })

  test("drill-down rejects tampered cursors, other people's snapshots and expired snapshots", async () => {
    const series = await netSalesSeries(world.db, world.manager, s01Query(world), world.clock.now)
    const page = await netSalesRows(
      world.db,
      world.manager,
      { snapshotId: series.snapshotId, limit: 1 },
      world.clock.now,
    )
    const cursor = page.nextCursor ?? ""
    const tampered = `${cursor.slice(0, -1)}${cursor.endsWith("A") ? "B" : "A"}`
    await assert.rejects(
      async () =>
        await netSalesRows(
          world.db,
          world.manager,
          { snapshotId: series.snapshotId, cursor: tampered },
          world.clock.now,
        ),
      fails(400, "INVALID_CURSOR"),
    )
    await assert.rejects(
      async () => await netSalesRows(world.db, world.owner, { snapshotId: series.snapshotId }, world.clock.now),
      fails(404, "SNAPSHOT_UNAVAILABLE"),
    )
    world.clock.advance(16 * 60 * 1000)
    await assert.rejects(
      async () => await netSalesRows(world.db, world.manager, { snapshotId: series.snapshotId }, world.clock.now),
      fails(410, "SNAPSHOT_EXPIRED"),
    )
  })

  test("revoking a grant stops drill-down from an existing snapshot", async () => {
    const series = await netSalesSeries(world.db, world.manager, s01Query(world), world.clock.now)
    await revokeGrant(world.db, world.owner, world.manager.personId, world.s01, world.clock.now)
    await assert.rejects(
      async () => await netSalesRows(world.db, world.manager, { snapshotId: series.snapshotId }, world.clock.now),
      fails(404, "LOCATION_UNAVAILABLE"),
    )
  })

  test("series queries validate their interval", async () => {
    const bad = [
      { fromLocal: "2026-11-07", toLocalExclusive: "2026-11-02" },
      { fromLocal: "2026-02-30", toLocalExclusive: "2026-03-02" },
      { fromLocal: "2025-01-01", toLocalExclusive: "2026-11-02" },
    ]
    for (const interval of bad) {
      await assert.rejects(
        async () =>
          await netSalesSeries(world.db, world.owner, { locationId: world.s01, ...interval }, world.clock.now),
        fails(422, "INTERVAL_INVALID"),
      )
    }
    await assert.rejects(
      async () =>
        await netSalesSeries(world.db, world.owner, { ...s01Query(world), currency: "usd" }, world.clock.now),
      fails(422, "CURRENCY_INVALID"),
    )
  })
})

test("a duplicate preview can recover its receipt after the preview is purged", async () => {
  const world = await createWorld()
  try {
    const first = await importS01(world)
    const repeat = await importS01(world)
    assert.equal(repeat.receipt.batchId, first.receipt.batchId)
    world.db.prepare("DELETE FROM import_preview WHERE id = ?").run(repeat.preview.previewId)
    assert.equal(
      (await commitImport(world.db, world.owner, repeat.preview.previewId, world.clock.now)).batchId,
      first.receipt.batchId,
    )
  } finally {
    world.close()
  }
})
