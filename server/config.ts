import { isAbsolute } from "node:path"

export type Config = {
  environment: "development" | "it"
  databasePath: string
  port: number
  host: "127.0.0.1"
}

export type ServiceConfig = (
  | { environment: "production"; postgresUrl: string; issuer: string }
  | { environment: "rehearsal"; databasePath: string }
) & {
  origin: URL
  host: "0.0.0.0" | "127.0.0.1"
  port: number
  certificatePath: string
  keyPath: string
}

/** The HTTPS entry point has its own profile and never infers one from a forwarded header. */
export function loadServiceConfig(env: Record<string, string | undefined>): ServiceConfig {
  const environment = env.RETAILPULSE_ENV
  if (environment !== "production" && environment !== "rehearsal") {
    throw new Error("The HTTPS service requires the production or rehearsal profile.")
  }
  const value = env.RETAILPULSE_ORIGIN ?? ""
  const origin = URL.parse(value)
  const host = origin?.hostname ?? ""
  const dns = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}$/
  const reserved = new Set(["test", "invalid", "example", "localhost", "local", "internal", "onion"])
  const port = Number(origin?.port || 443)
  const validHost =
    environment === "rehearsal"
      ? host === "localhost" && port >= 1024
      : host.length <= 253 && dns.test(host) && !reserved.has(host.split(".").at(-1) ?? "") && port === 443
  if (origin?.protocol !== "https:" || origin.origin !== value || !validHost) {
    throw new Error("RETAILPULSE_ORIGIN must be a canonical HTTPS origin for the selected profile.")
  }
  const databasePath = env.RETAILPULSE_DB ?? ""
  if (environment === "rehearsal" && (!isAbsolute(databasePath) || !databasePath.endsWith(".sqlite"))) {
    throw new Error("RETAILPULSE_DB must be an absolute .sqlite path on the service volume.")
  }
  const certificatePath = env.RETAILPULSE_TLS_CERT ?? ""
  const keyPath = env.RETAILPULSE_TLS_KEY ?? ""
  if (!isAbsolute(certificatePath) || !isAbsolute(keyPath)) {
    throw new Error("RETAILPULSE_TLS_CERT and RETAILPULSE_TLS_KEY must be absolute paths.")
  }
  const transport = {
    origin,
    host: environment === "rehearsal" ? "127.0.0.1" : "0.0.0.0",
    port,
    certificatePath,
    keyPath,
  } as const
  if (environment === "rehearsal") return { ...transport, environment, databasePath }
  const postgresUrl = env.RETAILPULSE_PG_URL
  if (!postgresUrl || databasePath || env.RETAILPULSE_IT_POSTGRES_URL) {
    throw new Error("Production requires RETAILPULSE_PG_URL and accepts no SQLite or IT database setting.")
  }
  return { ...transport, environment, postgresUrl, issuer: parseIssuer(env.RETAILPULSE_AUTH_ISSUER) }
}

export function parseIssuer(value: string | undefined) {
  const url = URL.parse(value ?? "")
  if (
    url?.protocol !== "https:" ||
    !/^[a-z0-9]+\.supabase\.co$/.test(url.hostname) ||
    value !== `${url.origin}/auth/v1`
  ) {
    throw new Error("RETAILPULSE_AUTH_ISSUER must be the canonical Supabase HTTPS issuer ending in /auth/v1.")
  }
  return value
}

/**
 * Startup configuration. This build serves synthetic local profiles only and always binds loopback;
 * there is deliberately no production profile and no host override.
 */
export function loadConfig(env: Record<string, string | undefined>): Config {
  const environment = env.RETAILPULSE_ENV
  if (environment !== "development" && environment !== "it") {
    throw new Error(
      "RETAILPULSE_ENV must be 'development' or 'it'; this loopback build has no production profile.",
    )
  }
  const databasePath = env.RETAILPULSE_DB ?? ""
  if (!/\.sqlite$/.test(databasePath)) throw new Error("RETAILPULSE_DB must name a dedicated .sqlite file.")
  const portText = env.RETAILPULSE_PORT ?? ""
  const port = Number(portText)
  if (!/^\d{4,5}$/.test(portText) || port < 1024 || port > 65535) {
    throw new Error("RETAILPULSE_PORT must be an unprivileged port number.")
  }
  return { environment, databasePath, port, host: "127.0.0.1" }
}
