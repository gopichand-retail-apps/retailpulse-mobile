import { isLocalDate } from "./ingest/sales-export.ts"

const dayMs = 86_400_000
const utcMidnight = (date: string) => Date.parse(`${date}T00:00:00Z`)

/**
 * Business-local calendar dates (YYYY-MM-DD) are compared as dates, never converted through UTC instants,
 * so a DST transition cannot move a line into another business day.
 */
export function addDays(date: string, days: number): string {
  return new Date(utcMidnight(date) + days * dayMs).toISOString().slice(0, 10)
}

export function daysBetween(from: string, toExclusive: string): number {
  return Math.round((utcMidnight(toExclusive) - utcMidnight(from)) / dayMs)
}

/** Half-open [from, toExclusive) interval of local dates, or null when it is invalid or too long. */
export function localDays(from: string, toExclusive: string, maxDays: number): string[] | null {
  if (!isLocalDate(from) || !isLocalDate(toExclusive)) return null
  const count = daysBetween(from, toExclusive)
  if (count < 1 || count > maxDays) return null
  return Array.from({ length: count }, (_, index) => addDays(from, index))
}
