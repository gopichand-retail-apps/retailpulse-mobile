import { parentPort, workerData } from "node:worker_threads"
import { openDatabase } from "../../server/db.ts"
import { Failure } from "../../server/failure.ts"
import type { Principal } from "../../server/identity/sessions.ts"
import { commitImport } from "../../server/ingest/imports.ts"

/** Test-only: commits one preview on its own SQLite connection after a shared start signal. */
const input = workerData as {
  path: string
  principal: Principal
  previewId: string
  barrier: SharedArrayBuffer
  at: string
}
const db = openDatabase(input.path)
const gate = new Int32Array(input.barrier)
parentPort?.postMessage({ ready: true })
Atomics.wait(gate, 0, 0)
try {
  const receipt = await commitImport(db, input.principal, input.previewId, () => new Date(input.at))
  parentPort?.postMessage({ outcome: receipt.replayed ? "replayed" : "committed", batchId: receipt.batchId })
} catch (error) {
  parentPort?.postMessage({ outcome: error instanceof Failure ? error.code : "UNEXPECTED" })
} finally {
  db.close()
}
