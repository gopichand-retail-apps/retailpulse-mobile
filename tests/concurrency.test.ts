import assert from "node:assert/strict"
import { afterEach, beforeEach, describe, test } from "node:test"
import { Worker } from "node:worker_threads"
import { openDatabase } from "../server/db.ts"
import { Failure } from "../server/failure.ts"
import { commitImport, previewImport } from "../server/ingest/imports.ts"
import { createWorld, exportOf, type World } from "./support/world.ts"

type Outcome = { outcome: string; batchId?: string }

/** Starts both workers, waits until each holds its own connection, then releases them together. */
async function race(world: World, previewIds: string[]): Promise<Outcome[]> {
  const barrier = new SharedArrayBuffer(4)
  const workers = previewIds.map(
    (previewId) =>
      new Worker(new URL("./support/commit-worker.ts", import.meta.url), {
        workerData: {
          path: world.file.path,
          principal: world.owner,
          previewId,
          barrier,
          at: world.clock.now().toISOString(),
        },
      }),
  )
  const ready = workers.map((worker) => new Promise((resolve) => worker.once("message", resolve)))
  const results = workers.map(
    (worker) =>
      new Promise<Outcome>((resolve, reject) => {
        worker.on("message", (message: Outcome & { ready?: boolean }) => {
          if (!message.ready) resolve(message)
        })
        worker.once("error", reject)
      }),
  )
  await Promise.all(ready)
  const gate = new Int32Array(barrier)
  Atomics.store(gate, 0, 1)
  Atomics.notify(gate, 0)
  return Promise.all(results)
}

describe("overlapping commits on separate SQLite connections", () => {
  let world: World
  const preview = async (csv: string, includesReturns = true) =>
    (
      await previewImport(
        world.db,
        world.owner,
        { sourceId: world.sourceId, locationId: world.s01, csv, includesReturns },
        world.clock.now,
      )
    ).previewId

  beforeEach(async () => {
    world = await createWorld()
  })
  afterEach(() => world.close())

  test("the same line in two previews is committed exactly once", async () => {
    const csv = exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,")
    const outcomes = await race(world, [await preview(csv), await preview(`${csv}\n`)])
    assert.deepEqual(outcomes.map((entry) => entry.outcome).sort(), ["PREVIEW_STALE", "committed"])
    const state = world.db
      .prepare(
        "SELECT (SELECT count(*) FROM sales_fact) AS facts, (SELECT current_revision FROM business) AS revision",
      )
      .get() as { facts: number; revision: number }
    assert.deepEqual({ ...state }, { facts: 1, revision: 1 })
  })

  test("a repeated commit of one preview returns the first receipt", async () => {
    const id = await preview(exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,"))
    const outcomes = await race(world, [id, id])
    assert.deepEqual(outcomes.map((entry) => entry.outcome).sort(), ["committed", "replayed"])
    assert.equal(outcomes[0]?.batchId, outcomes[1]?.batchId)
    const batches = world.db.prepare("SELECT count(*) AS n FROM import_batch").get() as { n: number }
    assert.equal(batches.n, 1)
  })

  test("two declarations for the same normalized file cannot both commit", async () => {
    const csv = exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,")
    const outcomes = await race(world, [await preview(csv), await preview(csv.replaceAll("\n", "\r\n"), false)])
    assert.deepEqual(outcomes.map((entry) => entry.outcome).sort(), ["IMPORT_DECLARATION_CONFLICT", "committed"])
    assert.equal(world.db.prepare("SELECT count(*) AS n FROM sales_fact").get()?.n, 1)
    assert.equal(world.db.prepare("SELECT count(*) AS n FROM import_batch").get()?.n, 1)
  })

  test("a writer that cannot get the lock fails retryably and writes nothing", async () => {
    const id = await preview(exportOf("A1,1,L1,sale,S01,2026-11-20,SKU-A,USD,1000,net_ex_tax,,"))
    const holder = openDatabase(world.file.path)
    const impatient = openDatabase(world.file.path, { busyTimeoutMs: 50 })
    try {
      holder.exec("BEGIN IMMEDIATE")
      await assert.rejects(
        async () => await commitImport(impatient, world.owner, id, world.clock.now),
        (error: unknown) => error instanceof Failure && error.status === 503 && error.code === "SERVICE_BUSY",
      )
      holder.exec("ROLLBACK")
      const receipt = await commitImport(impatient, world.owner, id, world.clock.now)
      assert.equal(receipt.replayed, false)
    } finally {
      holder.close()
      impatient.close()
    }
  })
})
