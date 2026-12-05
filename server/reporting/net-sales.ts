import { randomUUID } from "node:crypto"
import type { Clock } from "../audit.ts"
import { localDays } from "../dates.ts"
import { type Database, many, one, run } from "../db.ts"
import { allow, Failure } from "../failure.ts"
import { readableLocation } from "../identity/access.ts"
import type { Principal } from "../identity/sessions.ts"
import { openCursor, sealCursor } from "./cursor.ts"

export const netSalesDefinition = {
  metric: "net_sales",
  formulaVersion: 1,
  unit: "currency_minor",
  grain: "day",
  dimensions: ["location", "currency"],
  basis: "Accepted sale lines after discounts, excluding tax and delivery, plus signed approved return lines.",
  dateBasis: "Business-local posting date supplied by the source; half-open local-date intervals.",
} as const

const snapshotTtlMs = 15 * 60 * 1000
const maxDays = 366
type Coverage = "complete" | "partial" | "missing"
export type SeriesQuery = {
  locationId: string
  fromLocal: string
  toLocalExclusive: string
  currency?: string | undefined
}
type DaySum = { day: string; currency: string; net: number; n: number }

/** Facts visible at revision R: committed at or before R and not yet superseded at R. */
const visibleAt = "revision <= ? AND (superseded_revision IS NULL OR superseded_revision > ?)"

async function verifiedDays(
  db: Database,
  locationId: string,
  revision: number,
  query: SeriesQuery,
  days: string[],
) {
  const batches = await many<{
    source_id: string
    coverage_from: string
    coverage_to_exclusive: string
    includes_returns: number
    complete_coverage: number
    blocked_days_json: string | null
  }>(
    db,
    `SELECT source_id, coverage_from, coverage_to_exclusive, includes_returns, complete_coverage, blocked_days_json
     FROM import_batch WHERE location_id = ? AND revision <= ? AND coverage_from < ? AND coverage_to_exclusive > ?
     ORDER BY revision`,
    locationId,
    revision,
    query.toLocalExclusive,
    query.fromLocal,
  )
  const byDay = new Map(days.map((day) => [day, new Map<string, boolean>()]))
  for (const batch of batches) {
    const blocked = new Set(
      batch.blocked_days_json === null ? [] : (JSON.parse(batch.blocked_days_json) as string[]),
    )
    for (const [day, sources] of byDay) {
      if (day < batch.coverage_from || day >= batch.coverage_to_exclusive) continue
      if (blocked.has(day)) sources.set(batch.source_id, false)
      else if (batch.complete_coverage === 1) sources.set(batch.source_id, batch.includes_returns === 1)
      else if (!sources.has(batch.source_id)) sources.set(batch.source_id, false)
    }
  }
  return new Set(
    days.filter((day) => {
      const sources = byDay.get(day)
      return sources?.size && [...sources.values()].every(Boolean)
    }),
  )
}

function seriesFor(currency: string, days: string[], verified: Set<string>, sums: DaySum[]) {
  let total = 0
  let contributors = 0
  let anyUnknown = false
  const byDay = new Map(sums.filter((entry) => entry.currency === currency).map((entry) => [entry.day, entry]))
  const points = days.map((day) => {
    const sum = byDay.get(day)
    const count = sum?.n ?? 0
    const observedNet = sum?.net ?? 0
    const complete = verified.has(day)
    const observationCoverage: Coverage = complete ? "complete" : count > 0 ? "partial" : "missing"
    const valueMinor = complete || observedNet !== 0 ? observedNet : null
    contributors += count
    if (valueMinor === null) anyUnknown = true
    else total += valueMinor
    // Installed v1 clients require a null value to have legacy "missing" coverage.
    const coverage = valueMinor === null ? ("missing" as const) : observationCoverage
    return { start: day, coverage, observationCoverage, valueMinor, contributors: count }
  })
  const totalKnown = !anyUnknown && (total !== 0 || verified.size === days.length)
  return { currency, totalMinor: totalKnown ? total : null, contributors, points }
}

export async function netSalesSeries(db: Database, principal: Principal, query: SeriesQuery, now: Clock) {
  const location = await readableLocation(db, principal, query.locationId)
  const days = localDays(query.fromLocal, query.toLocalExclusive, maxDays)
  allow(days, 422, "INTERVAL_INVALID")
  allow(query.currency === undefined || /^[A-Z]{3}$/.test(query.currency), 422, "CURRENCY_INVALID")
  const currencyFilter = query.currency ?? null
  const revision =
    (await one<{ r: number }>(db, "SELECT current_revision AS r FROM business WHERE id = ?", principal.businessId))
      ?.r ?? 0
  const verified = await verifiedDays(db, location.id, revision, query, days)
  const sums = await many<DaySum>(
    db,
    `SELECT business_date AS day, currency, sum(net_minor) AS net, count(*) AS n FROM sales_fact
     WHERE business_id = ? AND location_id = ? AND business_date >= ? AND business_date < ? AND ${visibleAt}
     AND (CAST(? AS TEXT) IS NULL OR currency = ?) GROUP BY business_date, currency`,
    principal.businessId,
    location.id,
    query.fromLocal,
    query.toLocalExclusive,
    revision,
    revision,
    currencyFilter,
    currencyFilter,
  )
  const others = [...new Set(sums.map((sum) => sum.currency))].filter((c) => c !== location.currency).sort()
  const currencies = currencyFilter ? [currencyFilter] : [location.currency, ...others]
  const observed = new Set(sums.map((sum) => sum.day))
  const partialDays = days.filter((day) => !verified.has(day) && observed.has(day)).length
  const counts = {
    completeDays: verified.size,
    partialDays,
    missingDays: days.length - verified.size - partialDays,
  }
  const completeness: Coverage =
    counts.missingDays === days.length ? "missing" : counts.completeDays === days.length ? "complete" : "partial"
  // These are location-wide import bounds per source. The intervals can contain gaps.
  const sourceWatermarks = (
    await many<{
      sourceId: string
      sourceName: string
      coveredFrom: string
      coveredToExclusive: string
      lastIngestAt: string
    }>(
      db,
      `SELECT b.source_id AS "sourceId", s.name AS "sourceName", min(b.coverage_from) AS "coveredFrom",
     max(b.coverage_to_exclusive) AS "coveredToExclusive", max(b.committed_at) AS "lastIngestAt"
     FROM import_batch b JOIN data_source s ON s.id = b.source_id WHERE b.location_id = ? AND b.revision <= ?
     GROUP BY b.source_id, s.name ORDER BY s.name, b.source_id LIMIT 20`,
      location.id,
      revision,
    )
  ).map((row) => ({ ...row }))
  const at = now()
  const snapshotId = randomUUID()
  const expiresAt = new Date(at.getTime() + snapshotTtlMs).toISOString()
  await run(
    db,
    "DELETE FROM report_snapshot WHERE expires_at < ?",
    new Date(at.getTime() - 86_400_000).toISOString(),
  )
  await run(
    db,
    `INSERT INTO report_snapshot (id, business_id, person_id, location_id, metric, formula_version, from_local,
     to_local_exclusive, currency, revision, created_at, expires_at) VALUES (?,?,?,?,'net_sales',?,?,?,?,?,?,?)`,
    snapshotId,
    principal.businessId,
    principal.personId,
    location.id,
    netSalesDefinition.formulaVersion,
    query.fromLocal,
    query.toLocalExclusive,
    currencyFilter,
    revision,
    at.toISOString(),
    expiresAt,
  )
  return {
    snapshotId,
    metric: netSalesDefinition.metric,
    formulaVersion: netSalesDefinition.formulaVersion,
    revision,
    location: {
      id: location.id,
      code: location.code,
      name: location.name,
      timeZone: location.time_zone,
      currency: location.currency,
    },
    fromLocal: query.fromLocal,
    toLocalExclusive: query.toLocalExclusive,
    grain: "day" as const,
    completeness,
    coverage: counts,
    currencies: currencies.map((currency) => seriesFor(currency, days, verified, sums)),
    sourceWatermarks,
    detailAllowed: principal.role !== "restricted_viewer",
    generatedAt: at.toISOString(),
    expiresAt,
  }
}

type SnapshotRow = {
  id: string
  location_id: string
  from_local: string
  to_local_exclusive: string
  currency: string | null
  revision: number
  expires_at: string
}
export type DrillRow = {
  id: number
  businessDate: string
  currency: string
  kind: "sale" | "return"
  documentRef: string
  documentRevision: number
  lineRef: string
  sku: string
  netMinor: number
  originalDocumentRef: string | null
  originalLineRef: string | null
  batchId: string
}

/** Contributing lines of a snapshot. Rechecks role, ownership, expiry and the location grant on every page. */
export async function netSalesRows(
  db: Database,
  principal: Principal,
  query: { snapshotId: string; cursor?: string | undefined; limit?: number | undefined },
  now: Clock,
) {
  if (principal.role === "restricted_viewer") throw new Failure(403, "DETAIL_FORBIDDEN")
  const snapshot = await one<SnapshotRow>(
    db,
    `SELECT id, location_id, from_local, to_local_exclusive, currency, revision, expires_at FROM report_snapshot
     WHERE id = ? AND person_id = ? AND business_id = ?`,
    query.snapshotId,
    principal.personId,
    principal.businessId,
  )
  allow(snapshot, 404, "SNAPSHOT_UNAVAILABLE")
  allow(snapshot.expires_at > now().toISOString(), 410, "SNAPSHOT_EXPIRED")
  await readableLocation(db, principal, snapshot.location_id)
  const limit = query.limit ?? 50
  allow(Number.isInteger(limit) && limit >= 1 && limit <= 200, 422, "LIMIT_INVALID")
  const after = query.cursor ? await openCursor(db, snapshot.id, query.cursor) : { date: "", id: 0 }
  const rows = (
    await many<DrillRow>(
      db,
      `SELECT id, business_date AS "businessDate", currency, kind, document_ref AS "documentRef",
     document_revision AS "documentRevision", line_ref AS "lineRef", sku, net_minor AS "netMinor",
     original_document_ref AS "originalDocumentRef", original_line_ref AS "originalLineRef", batch_id AS "batchId"
     FROM sales_fact WHERE business_id = ? AND location_id = ? AND business_date >= ? AND business_date < ?
     AND ${visibleAt} AND (CAST(? AS TEXT) IS NULL OR currency = ?) AND (business_date > ? OR (business_date = ? AND id > ?))
     ORDER BY business_date, id LIMIT ?`,
      principal.businessId,
      snapshot.location_id,
      snapshot.from_local,
      snapshot.to_local_exclusive,
      snapshot.revision,
      snapshot.revision,
      snapshot.currency,
      snapshot.currency,
      after.date,
      after.date,
      after.id,
      limit + 1,
    )
  ).map((row) => ({ ...row }))
  const page = rows.slice(0, limit)
  const last = page.at(-1)
  return {
    snapshotId: snapshot.id,
    rows: page,
    nextCursor:
      rows.length > limit && last
        ? await sealCursor(db, snapshot.id, { date: last.businessDate, id: last.id })
        : null,
  }
}
