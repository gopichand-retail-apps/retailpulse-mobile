import { z } from "zod"
import { Failure } from "./failure.ts"
import { isLocalDate } from "./ingest/sales-export.ts"

/** Parses untrusted input; failures name fields and issue codes, never the submitted values. */
export function parseInput<T extends z.ZodType>(schema: T, value: unknown): z.infer<T> {
  const result = schema.safeParse(value)
  if (result.success) return result.data
  throw new Failure(
    422,
    "INVALID_INPUT",
    result.error.issues
      .slice(0, 20)
      .map((issue) => ({ field: issue.path.join(".") || "body", reason: issue.code })),
  )
}

/** Shape validation for transport and operator input. Business rules stay in the owning modules. */
export function isTimeZone(value: string): boolean {
  if (value !== "UTC" && !/^[A-Za-z_]+(\/[A-Za-z0-9_+-]+){1,2}$/.test(value)) return false
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: value })
    return true
  } catch {
    return false
  }
}

export const id = z.uuid()
export const login = z
  .string()
  .trim()
  .toLowerCase()
  .min(3)
  .max(254)
  .regex(/^[^\s@]+@[^\s@]+$/)
export const newPassword = z.string().min(12).max(256)
export const localDate = z.string().refine(isLocalDate, "invalid_date")
export const currencyCode = z.string().regex(/^[A-Z]{3}$/)
export const displayName = z.string().trim().min(1).max(80)

export const locationInput = z.object({
  code: z.string().regex(/^[A-Z0-9][A-Z0-9-]{0,15}$/),
  name: displayName,
  timeZone: z.string().max(64).refine(isTimeZone, "invalid_time_zone"),
  currency: currencyCode,
})
export type LocationInput = z.infer<typeof locationInput>

export const memberInput = z.object({
  login,
  displayName,
  role: z.enum(["location_manager", "restricted_viewer"]),
  password: newPassword,
  locationIds: z.array(id).min(1).max(50),
})
export type MemberInput = z.infer<typeof memberInput>

export const bootstrapInput = z.object({
  businessName: displayName,
  ownerLogin: login,
  ownerName: displayName,
  password: newPassword,
  location: locationInput,
  sourceName: displayName,
})
export type BootstrapInput = z.infer<typeof bootstrapInput>

export const signInInput = z.object({ login, password: z.string().min(1).max(256) })

export const previewInput = z.object({
  sourceId: id,
  locationId: id,
  csv: z.string().max(1_048_576),
  includesReturns: z.boolean(),
  completeCoverage: z.boolean().optional(),
  coverageFrom: localDate.optional(),
  coverageToExclusive: localDate.optional(),
})

export const seriesQuery = z.object({
  locationId: id,
  fromLocal: z.string().max(10),
  toLocalExclusive: z.string().max(10),
  currency: z.string().max(3).optional(),
})

export const rowsQuery = z.object({
  snapshotId: id,
  cursor: z.string().max(512).optional(),
  limit: z.coerce.number().int().optional(),
})
