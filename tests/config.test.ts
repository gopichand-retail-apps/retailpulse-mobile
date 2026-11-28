import assert from "node:assert/strict"
import { test } from "node:test"
import { loadConfig } from "../server/config.ts"

test("accepts an explicit local profile", () => {
  assert.deepEqual(
    loadConfig({
      RETAILPULSE_ENV: "development",
      RETAILPULSE_DB: ".local/dev/reporting.sqlite",
      RETAILPULSE_PORT: "47320",
    }),
    { environment: "development", databasePath: ".local/dev/reporting.sqlite", port: 47320, host: "127.0.0.1" },
  )
})

test("refuses production, missing databases and unsafe ports", () => {
  const base = { RETAILPULSE_ENV: "it", RETAILPULSE_DB: ".local/it/reporting.sqlite", RETAILPULSE_PORT: "47321" }
  assert.throws(() => loadConfig({ ...base, RETAILPULSE_ENV: "production" }), /RETAILPULSE_ENV/)
  assert.throws(() => loadConfig({ ...base, RETAILPULSE_ENV: undefined }), /RETAILPULSE_ENV/)
  assert.throws(() => loadConfig({ ...base, RETAILPULSE_DB: "" }), /RETAILPULSE_DB/)
  assert.throws(() => loadConfig({ ...base, RETAILPULSE_DB: "shared.db" }), /RETAILPULSE_DB/)
  assert.throws(() => loadConfig({ ...base, RETAILPULSE_PORT: "80" }), /RETAILPULSE_PORT/)
  assert.throws(() => loadConfig({ ...base, RETAILPULSE_PORT: "47321abc" }), /RETAILPULSE_PORT/)
})
