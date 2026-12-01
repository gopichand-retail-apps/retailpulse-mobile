import { randomUUID } from "node:crypto"
import { createServer, type IncomingMessage, type ServerResponse } from "node:http"
import type { RequestListener } from "node:http"
import { createServer as createTlsServer, type ServerOptions } from "node:https"
import { audit, type Clock, withCorrelation } from "./audit.ts"
import type { Database } from "./db.ts"
import { allow, Failure } from "./failure.ts"
import { authenticate, type Principal } from "./identity/sessions.ts"
import { buildRoutes, type Result, type Route } from "./routes.ts"

type LimitSettings = {
  signInPerMinute: number
  previewsPerMinute: number
  requestsPerMinute: number
  concurrent: number
}
export type ApiOptions = {
  clock?: Clock
  limits?: Partial<LimitSettings>
  log?: (line: string) => void
  tls?: { authority: string; credentials: Pick<ServerOptions, "key" | "cert"> }
}
const defaults: LimitSettings = {
  signInPerMinute: 20,
  previewsPerMinute: 12,
  requestsPerMinute: 600,
  concurrent: 8,
}

const messages: Record<string, string> = {
  INTERNAL: "The request could not be completed.",
  UNAUTHENTICATED: "Sign in again.",
  RATE_LIMITED: "Too many requests. Try again later.",
}

/** Admission budgets are shared by callers to this one process. */
class Admission {
  private readonly windows = new Map<string, { until: number; count: number }>()
  private running = 0
  private readonly now: Clock
  private readonly concurrent: number
  constructor(now: Clock, concurrent: number) {
    this.now = now
    this.concurrent = concurrent
  }

  charge(key: string, allowance: number) {
    const at = this.now().getTime()
    for (const [name, window] of this.windows) if (window.until <= at) this.windows.delete(name)
    const window = this.windows.get(key) ?? { until: at + 60_000, count: 0 }
    allow(this.windows.size < 4096 || this.windows.has(key), 429, "RATE_LIMITED")
    allow(window.count < allowance, 429, "RATE_LIMITED")
    window.count++
    this.windows.set(key, window)
  }

  enter(): () => void {
    allow(this.running < this.concurrent, 429, "RATE_LIMITED")
    this.running++
    return () => {
      this.running--
    }
  }
}

async function readJson(req: IncomingMessage, limit: number): Promise<unknown> {
  allow(req.headers["content-type"]?.split(";")[0]?.trim() === "application/json", 415, "UNSUPPORTED_MEDIA")
  allow(Number(req.headers["content-length"] ?? 0) <= limit, 413, "BODY_TOO_LARGE")
  const chunks: Buffer[] = []
  let size = 0
  for await (const data of req.iterator({ destroyOnReturn: false })) {
    const chunk = Buffer.isBuffer(data) ? data : Buffer.from(String(data))
    size += chunk.length
    allow(size <= limit, 413, "BODY_TOO_LARGE")
    chunks.push(chunk)
  }
  try {
    return JSON.parse(Buffer.concat(chunks, size).toString("utf8"))
  } catch {
    throw new Failure(400, "INVALID_JSON")
  }
}

function checkCaller(req: IncomingMessage, authority?: string) {
  const port = req.socket.localPort
  const allowedHosts = authority ? [authority] : [`127.0.0.1:${port}`, `localhost:${port}`]
  allow(allowedHosts.includes(req.headers.host ?? ""), 403, "HOST_REJECTED")
  const site = req.headers["sec-fetch-site"]
  allow(req.headers.origin === undefined && (site === undefined || site === "none"), 403, "ORIGIN_REJECTED")
}

function send(res: ServerResponse, correlationId: string, result: Result, retryAfter?: number) {
  res.statusCode = result.status
  res.setHeader("Cache-Control", "no-store")
  res.setHeader("X-Content-Type-Options", "nosniff")
  res.setHeader("X-Correlation-Id", correlationId)
  if (retryAfter) res.setHeader("Retry-After", String(retryAfter))
  if (result.data === undefined) return res.end()
  res.setHeader("Content-Type", "application/json; charset=utf-8")
  res.end(JSON.stringify(result.data))
}

export function createApi(db: Database, options: ApiOptions = {}) {
  const now = options.clock ?? (() => new Date())
  const limits = { ...defaults, ...options.limits }
  const admission = new Admission(now, limits.concurrent)
  const routes = buildRoutes(db, now)

  async function dispatch(req: IncomingMessage, state: { route?: Route; principal?: Principal }): Promise<Result> {
    checkCaller(req, options.tls?.authority)
    const uri = req.url ?? ""
    allow(uri.startsWith("/") && !uri.startsWith("//") && uri.length <= 2048, 400, "INVALID_PATH")
    const url = new URL(uri, "http://127.0.0.1")
    const route = routes.find((entry) => entry.method === req.method && entry.pattern.test(url.pathname))
    allow(route, 404, "ROUTE_UNAVAILABLE")
    state.route = route
    const release = admission.enter()
    try {
      const principal = route.authenticated ? authenticate(db, req.headers.authorization, now) : null
      if (principal) {
        state.principal = principal
        admission.charge(`person:${principal.personId}`, limits.requestsPerMinute)
      }
      const body = route.bodyLimit > 0 ? await readJson(req, route.bodyLimit) : undefined
      return await route.handle({
        principal,
        params: route.pattern.exec(url.pathname)?.slice(1) ?? [],
        query: url.searchParams,
        body,
        admit: (bucket) =>
          bucket === "signIn"
            ? admission.charge("sign-in", limits.signInPerMinute)
            : admission.charge(`preview:${principal?.personId}`, limits.previewsPerMinute),
      })
    } finally {
      release()
    }
  }

  function recordDenial(state: { route?: Route; principal?: Principal }, failure: Failure) {
    if (!state.principal || !state.route || ![403, 404].includes(failure.status)) return
    try {
      const { businessId, personId } = state.principal
      const action = `${state.route.method} ${state.route.name}`
      audit(db, { businessId, actorId: personId, action, target: null, result: `denied:${failure.code}` }, now)
    } catch {
      // Audit storage failure must not change the response; the request already failed closed.
    }
  }

  const handle: RequestListener = (req, res) => {
    const correlationId = randomUUID()
    const started = performance.now()
    const state: { route?: Route; principal?: Principal } = {}
    void withCorrelation(correlationId, async () => {
      let result: Result
      try {
        result = await dispatch(req, state)
      } catch (error) {
        const failure = error instanceof Failure ? error : new Failure(500, "INTERNAL")
        recordDenial(state, failure)
        const { code, fieldErrors } = failure
        const message = messages[code] ?? "The request was refused."
        result = {
          status: failure.status,
          data: { error: { code, message, correlationId, ...(fieldErrors ? { fieldErrors } : {}) } },
        }
      }
      send(res, correlationId, result, result.status === 429 ? 60 : undefined)
      const route = state.route ? `${state.route.method} ${state.route.name}` : "unmatched"
      const elapsed = Math.round(performance.now() - started)
      options.log?.(
        JSON.stringify({ at: now().toISOString(), correlationId, route, status: result.status, ms: elapsed }),
      )
    })
  }
  return options.tls
    ? createTlsServer({ ...options.tls.credentials, minVersion: "TLSv1.2", handshakeTimeout: 10_000 }, handle)
    : createServer(handle)
}
