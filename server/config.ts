export type Config = {
  environment: "development" | "it"
  databasePath: string
  port: number
  host: "127.0.0.1"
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
