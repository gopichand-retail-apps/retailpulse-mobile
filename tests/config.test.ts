import assert from "node:assert/strict"
import { resolve } from "node:path"
import { test } from "node:test"
import { loadConfig, loadServiceConfig } from "../server/config.ts"
import { PostgresStore } from "../server/postgres.ts"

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

test("isolates the HTTPS rehearsal and requires a canonical DNS origin in production", () => {
  const base = {
    RETAILPULSE_ENV: "production",
    RETAILPULSE_ORIGIN: "https://reports.example.com",
    RETAILPULSE_PG_URL: "postgresql://rp_runtime:fixture@db.example.com/reporting",
    RETAILPULSE_AUTH_ISSUER: "https://fixture.supabase.co/auth/v1",
    RETAILPULSE_TLS_CERT: resolve("private/cert.pem"),
    RETAILPULSE_TLS_KEY: resolve("private/key.pem"),
  }
  assert.equal(loadServiceConfig(base).host, "0.0.0.0")
  assert.equal(loadServiceConfig(base).port, 443)
  for (const value of [
    "",
    "http://reports.example.com",
    "https://127.0.0.1",
    "https://reports.example",
    "https://localhost:443",
    "https://reports.example.com:8443",
    "https://reports.example.com/path",
    "https://u@reports.example.com",
    "https://reports.example.com/",
    "https://reports.example.com#fragment",
  ])
    assert.throws(() => loadServiceConfig({ ...base, RETAILPULSE_ORIGIN: value }), /RETAILPULSE_ORIGIN/)
  assert.throws(() => loadServiceConfig({ ...base, RETAILPULSE_ENV: "it" }), /requires the production/)
  assert.throws(() => loadServiceConfig({ ...base, RETAILPULSE_DB: "reporting.sqlite" }), /RETAILPULSE_PG_URL/)
  assert.throws(() => loadServiceConfig({ ...base, RETAILPULSE_TLS_KEY: undefined }), /RETAILPULSE_TLS/)
  const rehearsal = {
    ...base,
    RETAILPULSE_ENV: "rehearsal",
    RETAILPULSE_DB: resolve("private/reporting.sqlite"),
    RETAILPULSE_ORIGIN: "https://localhost:47337",
  }
  assert.equal(loadServiceConfig(rehearsal).host, "127.0.0.1")
  assert.equal(loadServiceConfig(rehearsal).port, 47337)
  assert.throws(() => loadServiceConfig({ ...rehearsal, RETAILPULSE_ORIGIN: "https://reports.example.com" }))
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

test("production PostgreSQL rejects invalid DSNs without putting credentials in the error", () => {
  const bad = [
    "plaintext-secret",
    "postgres://rp:plaintext-secret@127.0.0.1/book",
    "postgres://rp:plaintext-secret@db.test/book?sslmode=disable",
  ]
  for (const url of bad) {
    assert.throws(
      () => new PostgresStore(url),
      (error: unknown) => {
        assert.ok(error instanceof Error)
        assert.match(error.message, /scoped PostgreSQL URL/)
        assert.doesNotMatch(error.message, /plaintext-secret/)
        return true
      },
    )
  }
})
