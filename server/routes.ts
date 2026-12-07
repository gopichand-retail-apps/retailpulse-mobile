import { DatabaseSync } from "node:sqlite"
import type { Clock } from "./audit.ts"
import { id, parseInput, previewInput, rowsQuery, seriesQuery, signInInput } from "./contracts.ts"
import type { Database } from "./db.ts"
import { allow } from "./failure.ts"
import { addLocation, addMember, describeScope, revokeGrant } from "./identity/directory.ts"
import { type Principal, signIn, signOut } from "./identity/sessions.ts"
import { commitImport, previewImport } from "./ingest/imports.ts"
import { currentSchemaVersion, schemaVersion } from "./migrate.ts"
import { postgresVersion } from "./postgres-migrate.ts"
import { netSalesDefinition, netSalesRows, netSalesSeries } from "./reporting/net-sales.ts"

export type Result = { status: number; data?: unknown }
export type RouteContext = {
  db: Database
  principal: Principal | null
  params: string[]
  query: URLSearchParams
  body: unknown
  admit: (bucket: "signIn" | "preview") => void
}
export type Route = {
  method: "GET" | "POST" | "DELETE"
  name: string
  pattern: RegExp
  authenticated: boolean
  bodyLimit: number
  handle: (context: RouteContext) => Result | Promise<Result>
}

const uuid = "([0-9a-fA-F-]{36})"
const json = 64 * 1024
const exportBody = 1_536 * 1024

function principalOf(context: RouteContext): Principal {
  allow(context.principal, 401, "UNAUTHENTICATED")
  return context.principal
}

/** Every route is listed here; anything else is ROUTE_UNAVAILABLE. Only health and sign-in are anonymous. */
export function buildRoutes(now: Clock, connected: boolean): Route[] {
  const route = (
    method: Route["method"],
    name: string,
    handle: Route["handle"],
    options: { authenticated?: boolean; bodyLimit?: number } = {},
  ): Route => ({
    method,
    name,
    pattern: new RegExp(`^${name.replaceAll(":id", uuid)}$`),
    authenticated: options.authenticated ?? true,
    bodyLimit: options.bodyLimit ?? (method === "POST" ? json : 0),
    handle,
  })
  return [
    route("GET", "/healthz", () => ({ status: 200, data: { status: "ok" } }), { authenticated: false }),
    route(
      "GET",
      "/readyz",
      async ({ db }) => {
        const version = db instanceof DatabaseSync ? currentSchemaVersion(db) : await postgresVersion(db)
        allow(version === schemaVersion, 503, "SCHEMA_UNAVAILABLE")
        return { status: 200, data: { status: "ok", schemaVersion } }
      },
      { authenticated: false },
    ),
    route(
      "POST",
      "/v1/sessions",
      async (context) => {
        const input = parseInput(signInInput, context.body)
        context.admit("signIn")
        return { status: 201, data: await signIn(context.db, input, now) }
      },
      { authenticated: false },
    ),
    route("DELETE", "/v1/sessions/current", async (context) => {
      await signOut(context.db, principalOf(context), now)
      return { status: 204 }
    }),
    route("GET", "/v1/scope", async (context) => ({
      status: 200,
      data: await describeScope(context.db, principalOf(context)),
    })),
    route("GET", "/v1/metrics", () => ({ status: 200, data: { metrics: [netSalesDefinition] } })),
    route("POST", "/v1/locations", async (context) => ({
      status: 201,
      data: await addLocation(context.db, principalOf(context), context.body, now),
    })),
    route("POST", "/v1/members", async (context) => ({
      status: 201,
      data: await addMember(context.db, principalOf(context), context.body, now),
    })),
    route("DELETE", "/v1/members/:id/grants/:id", async (context) => {
      const [personId, locationId] = context.params.map((value) => parseInput(id, value))
      await revokeGrant(context.db, principalOf(context), personId ?? "", locationId ?? "", now)
      return { status: 204 }
    }),
    route(
      "POST",
      "/v1/imports/previews",
      async (context) => {
        const principal = principalOf(context)
        const input = parseInput(previewInput, context.body)
        context.admit("preview")
        return { status: 200, data: await previewImport(context.db, principal, input, now) }
      },
      { bodyLimit: exportBody },
    ),
    route(
      "POST",
      "/v1/imports/previews/:id/commit",
      async (context) => {
        const receipt = await commitImport(
          context.db,
          principalOf(context),
          parseInput(id, context.params[0]),
          now,
        )
        return { status: receipt.replayed ? 200 : 201, data: receipt }
      },
      { bodyLimit: 0 },
    ),
    route("GET", "/v1/reports/net_sales/series", async (context) => {
      const query = parseInput(seriesQuery, Object.fromEntries(context.query))
      return { status: 200, data: await netSalesSeries(context.db, principalOf(context), query, now) }
    }),
    route("GET", "/v1/reports/net_sales/rows", async (context) => {
      const query = parseInput(rowsQuery, Object.fromEntries(context.query))
      return { status: 200, data: await netSalesRows(context.db, principalOf(context), query, now) }
    }),
  ].filter(
    (route) =>
      !connected ||
      !(
        route.name === "/v1/sessions" ||
        route.name === "/v1/sessions/current" ||
        (route.name === "/v1/members" && route.method === "POST")
      ),
  )
}
