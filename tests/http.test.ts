import assert from "node:assert/strict"
import { request as httpRequest, type Server } from "node:http"
import type { AddressInfo } from "node:net"
import { after, before, describe, test } from "node:test"
import { openDatabase } from "../server/db.ts"
import { createApi } from "../server/http.ts"
import { createWorld, fixtureS01, passwords, type World } from "./support/world.ts"

type Reply = { status: number; headers: Headers; body: Record<string, unknown> }

function listen(server: Server): Promise<number> {
  return new Promise((resolve) =>
    server.listen(0, "127.0.0.1", () => resolve((server.address() as AddressInfo).port)),
  )
}

function client(port: number) {
  return async (
    method: string,
    path: string,
    options: { token?: string; body?: unknown; headers?: Record<string, string> } = {},
  ): Promise<Reply> => {
    const headers: Record<string, string> = { ...options.headers }
    if (options.token) headers.authorization = `Bearer ${options.token}`
    if (options.body !== undefined) headers["content-type"] ??= "application/json"
    const response = await fetch(`http://127.0.0.1:${port}${path}`, {
      method,
      headers,
      ...(options.body !== undefined
        ? { body: typeof options.body === "string" ? options.body : JSON.stringify(options.body) }
        : {}),
    })
    const text = await response.text()
    return { status: response.status, headers: response.headers, body: text ? JSON.parse(text) : {} }
  }
}

function rawGet(port: number, path: string, headers: Record<string, string>): Promise<Reply> {
  return new Promise((resolve, reject) => {
    const req = httpRequest({ host: "127.0.0.1", port, path, method: "GET", headers }, (res) => {
      let text = ""
      res.on("data", (chunk) => {
        text += chunk
      })
      res.on("end", () =>
        resolve({ status: res.statusCode ?? 0, headers: new Headers(), body: text ? JSON.parse(text) : {} }),
      )
    })
    req.on("error", reject)
    req.end()
  })
}

const errorCode = (reply: Reply) => (reply.body.error as { code: string } | undefined)?.code

describe("loopback reporting API", () => {
  let world: World
  let server: Server
  let port: number
  let call: ReturnType<typeof client>

  before(async () => {
    world = await createWorld()
    server = createApi(world.db, { clock: world.clock.now, limits: { signInPerMinute: 10 } })
    port = await listen(server)
    call = client(port)
  })
  after(() => {
    server.close()
    world.close()
  })

  const signIn = async (login: string, password: string) => {
    const reply = await call("POST", "/v1/sessions", { body: { login, password } })
    assert.equal(reply.status, 201)
    return String(reply.body.token)
  }

  test("reports liveness and schema readiness", async () => {
    assert.equal((await call("GET", "/healthz")).status, 200)
    const ready = await call("GET", "/readyz")
    assert.deepEqual([ready.status, ready.body.schemaVersion], [200, 4])
  })

  test("returns a sanitized error envelope with a correlation ID", async () => {
    const reply = await call("POST", "/v1/sessions", {
      body: { login: "owner@retailpulse.test", password: "wrong-guess" },
    })
    assert.equal(reply.status, 401)
    const error = reply.body.error as { code: string; correlationId: string; message: string }
    assert.equal(error.code, "INVALID_CREDENTIALS")
    assert.equal(error.correlationId, reply.headers.get("x-correlation-id"))
    assert.equal(reply.headers.get("cache-control"), "no-store")
    assert.equal(JSON.stringify(reply.body).includes("at "), false)
  })

  test("rejects foreign Host and browser Origin headers before any work", async () => {
    const host = await rawGet(port, "/healthz", { host: "evil.example:80" })
    assert.deepEqual([host.status, errorCode(host)], [403, "HOST_REJECTED"])
    const origin = await call("GET", "/healthz", { headers: { origin: "http://evil.example" } })
    assert.deepEqual([origin.status, errorCode(origin)], [403, "ORIGIN_REJECTED"])
  })

  test("bounds request bodies and media types", async () => {
    const wrongType = await call("POST", "/v1/sessions", { body: "x", headers: { "content-type": "text/plain" } })
    assert.deepEqual([wrongType.status, errorCode(wrongType)], [415, "UNSUPPORTED_MEDIA"])
    const broken = await call("POST", "/v1/sessions", { body: "{" })
    assert.deepEqual([broken.status, errorCode(broken)], [400, "INVALID_JSON"])
    const huge = await call("POST", "/v1/sessions", { body: { login: "a@b.c", password: "x".repeat(70_000) } })
    assert.deepEqual([huge.status, errorCode(huge)], [413, "BODY_TOO_LARGE"])
    const shape = await call("POST", "/v1/sessions", { body: { login: 4 } })
    assert.deepEqual([shape.status, errorCode(shape)], [422, "INVALID_INPUT"])
    const route = await call("GET", "/v1/unknown")
    assert.deepEqual([route.status, errorCode(route)], [404, "ROUTE_UNAVAILABLE"])
  })

  test("owner imports and a second scoped session reconciles the same report and rows", async () => {
    const owner = await signIn("owner@retailpulse.test", passwords.owner)
    const scope = await call("GET", "/v1/scope", { token: owner })
    assert.equal((scope.body.locations as unknown[]).length, 2)
    const preview = await call("POST", "/v1/imports/previews", {
      token: owner,
      body: {
        sourceId: world.sourceId,
        locationId: world.s01,
        csv: fixtureS01,
        includesReturns: true,
        completeCoverage: true,
        coverageFrom: "2026-11-02",
        coverageToExclusive: "2026-11-07",
      },
    })
    assert.equal(preview.status, 200)
    const commit = await call("POST", `/v1/imports/previews/${preview.body.previewId}/commit`, { token: owner })
    assert.deepEqual([commit.status, commit.body.revision], [201, 1])
    const replay = await call("POST", `/v1/imports/previews/${preview.body.previewId}/commit`, { token: owner })
    assert.deepEqual([replay.status, replay.body.batchId, replay.body.replayed], [200, commit.body.batchId, true])

    const manager = await signIn("manager.s01@retailpulse.test", passwords.manager)
    const own = await call("GET", "/v1/scope", { token: manager })
    assert.deepEqual(
      (own.body.locations as { code: string }[]).map((l) => l.code),
      ["S01"],
    )
    const query = `locationId=${world.s01}&fromLocal=2026-11-02&toLocalExclusive=2026-11-06&currency=USD`
    const series = await call("GET", `/v1/reports/net_sales/series?${query}`, { token: manager })
    const usd = (series.body.currencies as { totalMinor: number }[])[0]
    assert.deepEqual([series.status, usd?.totalMinor], [200, 6049])
    const first = await call("GET", `/v1/reports/net_sales/rows?snapshotId=${series.body.snapshotId}&limit=4`, {
      token: manager,
    })
    const next = encodeURIComponent(String(first.body.nextCursor))
    const second = await call(
      "GET",
      `/v1/reports/net_sales/rows?snapshotId=${series.body.snapshotId}&cursor=${next}`,
      {
        token: manager,
      },
    )
    const rows = [...(first.body.rows as { netMinor: number }[]), ...(second.body.rows as { netMinor: number }[])]
    assert.deepEqual(
      rows.map((row) => row.netMinor),
      [1000, 2500, -200, 1999, 750],
    )
    assert.equal(
      rows.reduce((sum, row) => sum + row.netMinor, 0),
      6049,
    )
  })

  test("denies other roles and locations, and audits the denial", async () => {
    const manager = await signIn("manager.s01@retailpulse.test", passwords.manager)
    const elsewhere = await call(
      "GET",
      `/v1/reports/net_sales/series?locationId=${world.s02}&fromLocal=2026-11-02&toLocalExclusive=2026-11-03`,
      { token: manager },
    )
    assert.deepEqual([elsewhere.status, errorCode(elsewhere)], [404, "LOCATION_UNAVAILABLE"])
    const importing = await call("POST", "/v1/imports/previews", {
      token: manager,
      body: { sourceId: world.sourceId, locationId: world.s01, csv: fixtureS01, includesReturns: true },
    })
    assert.deepEqual([importing.status, errorCode(importing)], [403, "ROLE_FORBIDDEN"])
    const members = await call("POST", "/v1/members", { token: manager, body: {} })
    assert.deepEqual([members.status, errorCode(members)], [403, "ROLE_FORBIDDEN"])
    const denied = world.db
      .prepare("SELECT action, result, correlation_id FROM audit_event WHERE result = 'denied:ROLE_FORBIDDEN'")
      .all() as { action: string; correlation_id: string }[]
    assert.ok(denied.some((row) => row.action === "POST /v1/imports/previews" && row.correlation_id))
    const viewer = await signIn("viewer.s01@retailpulse.test", passwords.viewer)
    const viewerScope = await call("GET", "/v1/scope", { token: viewer })
    assert.deepEqual(viewerScope.body.capabilities, { import: false, detail: false })
  })

  test("owner manages locations, members and grant revocation", async () => {
    const owner = await signIn("owner@retailpulse.test", passwords.owner)
    const created = await call("POST", "/v1/locations", {
      token: owner,
      body: { code: "S03", name: "Quay Lane", timeZone: "Europe/London", currency: "GBP" },
    })
    assert.equal(created.status, 201)
    const badZone = await call("POST", "/v1/locations", {
      token: owner,
      body: { code: "S04", name: "Nowhere", timeZone: "Mars/Olympus", currency: "GBP" },
    })
    assert.deepEqual([badZone.status, errorCode(badZone)], [422, "INVALID_INPUT"])
    const member = await call("POST", "/v1/members", {
      token: owner,
      body: {
        login: "manager.s03@retailpulse.test",
        displayName: "Synthetic Quay Manager",
        role: "location_manager",
        password: passwords.quay,
        locationIds: [created.body.id],
      },
    })
    assert.equal(member.status, 201)
    const quay = await signIn("manager.s03@retailpulse.test", passwords.quay)
    const revoke = await call("DELETE", `/v1/members/${member.body.id}/grants/${created.body.id}`, {
      token: owner,
    })
    assert.equal(revoke.status, 204)
    const after = await call("GET", "/v1/scope", { token: quay })
    assert.deepEqual(after.body.locations, [])
  })

  test("sign-out revokes the token and idle sessions expire", async () => {
    const token = await signIn("viewer.s01@retailpulse.test", passwords.viewer)
    assert.equal((await call("GET", "/v1/scope", { token })).status, 200)
    assert.equal((await call("DELETE", "/v1/sessions/current", { token })).status, 204)
    assert.equal((await call("GET", "/v1/scope", { token })).status, 401)
    const idle = await signIn("viewer.s01@retailpulse.test", passwords.viewer)
    world.clock.advance(61 * 60 * 1000)
    const expired = await call("GET", "/v1/scope", { token: idle })
    assert.deepEqual([expired.status, errorCode(expired)], [401, "UNAUTHENTICATED"])
  })

  test("limits sign-in attempts with a stable 429", async () => {
    let last: Reply | undefined
    for (let attempt = 0; attempt < 12; attempt++) {
      last = await call("POST", "/v1/sessions", { body: { login: "nobody@retailpulse.test", password: "wrong" } })
    }
    assert.deepEqual([last?.status, last && errorCode(last)], [429, "RATE_LIMITED"])
    assert.equal(last?.headers.get("retry-after"), "60")
  })
})

describe("durability", () => {
  test("committed facts survive closing and reopening the database and API", async () => {
    const world = await createWorld()
    const commit = async (port: number) => {
      const call = client(port)
      const owner = await call("POST", "/v1/sessions", {
        body: { login: "owner@retailpulse.test", password: passwords.owner },
      })
      const token = String(owner.body.token)
      const preview = await call("POST", "/v1/imports/previews", {
        token,
        body: {
          sourceId: world.sourceId,
          locationId: world.s01,
          csv: fixtureS01,
          includesReturns: true,
          completeCoverage: true,
          coverageFrom: "2026-11-02",
          coverageToExclusive: "2026-11-07",
        },
      })
      await call("POST", `/v1/imports/previews/${preview.body.previewId}/commit`, { token })
    }
    const first = createApi(world.db, { clock: world.clock.now })
    try {
      await commit(await listen(first))
    } finally {
      first.close()
      world.db.close()
    }

    const reopened = openDatabase(world.file.path)
    const second = createApi(reopened, { clock: world.clock.now })
    try {
      const call = client(await listen(second))
      const manager = await call("POST", "/v1/sessions", {
        body: { login: "manager.s01@retailpulse.test", password: passwords.manager },
      })
      const series = await call(
        "GET",
        `/v1/reports/net_sales/series?locationId=${world.s01}&fromLocal=2026-11-02&toLocalExclusive=2026-11-06`,
        { token: String(manager.body.token) },
      )
      assert.deepEqual(
        (series.body.currencies as { currency: string; totalMinor: number }[]).map((c) => [
          c.currency,
          c.totalMinor,
        ]),
        [
          ["USD", 6049],
          ["CAD", 4200],
        ],
      )
    } finally {
      second.close()
      reopened.close()
      world.file.cleanup()
    }
  })

  test("an unexpected failure returns a generic 500 without internals", async () => {
    const world = await createWorld()
    const server = createApi(world.db, { clock: world.clock.now })
    try {
      const call = client(await listen(server))
      world.db.close()
      const reply = await call("GET", "/readyz")
      assert.deepEqual([reply.status, errorCode(reply)], [500, "INTERNAL"])
      assert.equal(JSON.stringify(reply.body).toLowerCase().includes("database"), false)
    } finally {
      server.close()
      world.file.cleanup()
    }
  })
})
