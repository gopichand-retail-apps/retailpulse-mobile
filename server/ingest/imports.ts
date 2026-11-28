import { createHash, randomUUID } from "node:crypto"
import { audit, type Clock } from "../audit.ts"
import { addDays, localDays } from "../dates.ts"
import { type Database, one, run, transact } from "../db.ts"
import { allow, Failure } from "../failure.ts"
import { readableLocation, requireRole } from "../identity/access.ts"
import type { Principal } from "../identity/sessions.ts"
import { type Classified, classify, type ImportContext, signatureOf } from "./classify.ts"
import { parseSalesExport, type RowRejection, type SalesLine, salesExportSchema } from "./sales-export.ts"

export type PreviewInput = {
  sourceId: string
  locationId: string
  csv: string
  includesReturns: boolean
  completeCoverage?: boolean | undefined
  coverageFrom?: string | undefined
  coverageToExclusive?: string | undefined
}
type Counts = { accepted: number; duplicate: number; correction: number; rejected: number }
type Total = { currency: string; lines: number; netMinor: number }

const previewTtlMs = 15 * 60 * 1000
const maxCoverageDays = 92
const maxCsvBytes = 1_048_576
const shownRejections = 200

class ReconciliationError extends Error {}

function resolveCoverage(input: PreviewInput, lines: SalesLine[]) {
  let from = input.coverageFrom
  let to = input.coverageToExclusive
  if (from === undefined && to === undefined) {
    allow(!input.completeCoverage, 422, "COVERAGE_REQUIRED")
    const dates = lines.map((line) => line.businessDate).sort()
    const first = dates[0]
    const last = dates.at(-1)
    allow(first && last, 422, "COVERAGE_REQUIRED")
    from = first
    to = addDays(last, 1)
  }
  allow(from !== undefined && to !== undefined, 422, "COVERAGE_REQUIRED")
  allow(localDays(from, to, maxCoverageDays), 422, "COVERAGE_INVALID")
  return { coverageFrom: from, coverageToExclusive: to }
}

function blockedDays(
  parsed: ReturnType<typeof parseSalesExport>,
  classified: Classified,
  { coverageFrom, coverageToExclusive }: ImportContext,
) {
  const dates = new Set(parsed.rejectedDates)
  if (dates.has(null)) return localDays(coverageFrom, coverageToExclusive, maxCoverageDays)
  const byRow = new Map(parsed.lines.map((line) => [line.rowNumber, line.businessDate]))
  for (const rejection of classified.rejections) dates.add(byRow.get(rejection.rowNumber) ?? null)
  return [...dates].filter((date) => date !== null && coverageFrom <= date && date < coverageToExclusive).sort()
}

function fileIdentity(csv: string) {
  const hash = (text: string) => createHash("sha256").update(text, "utf8").digest("hex")
  const normalized = csv.replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n")
  return { fileSha256: hash(normalized), rawFileSha256: normalized === csv ? null : hash(csv) }
}

function totalsOf(lines: SalesLine[]): Total[] {
  const byCurrency = new Map<string, Total>()
  for (const line of lines) {
    const total = byCurrency.get(line.currency) ?? { currency: line.currency, lines: 0, netMinor: 0 }
    total.lines++
    total.netMinor += line.netMinor
    byCurrency.set(line.currency, total)
  }
  return [...byCurrency.values()].sort((a, b) => a.currency.localeCompare(b.currency))
}

function countsOf(classified: Classified): Counts {
  return {
    accepted: classified.accepted.length,
    duplicate: classified.duplicates,
    correction: classified.corrections.length,
    rejected: classified.rejections.length,
  }
}

export function previewImport(db: Database, principal: Principal, input: PreviewInput, now: Clock) {
  requireRole(principal, "owner")
  const location = readableLocation(db, principal, input.locationId)
  const source = one(
    db,
    "SELECT 1 FROM data_source WHERE id = ? AND business_id = ?",
    input.sourceId,
    principal.businessId,
  )
  allow(source, 404, "SOURCE_UNAVAILABLE")
  allow(Buffer.byteLength(input.csv, "utf8") <= maxCsvBytes, 413, "EXPORT_TOO_LARGE")
  const { fileSha256, rawFileSha256 } = fileIdentity(input.csv)
  const parsed = parseSalesExport(input.csv, { locationCode: location.code })
  const coverage = resolveCoverage(input, parsed.lines)
  const declaration = {
    ...coverage,
    includesReturns: input.includesReturns,
    completeCoverage: input.completeCoverage === true,
  }
  const context: ImportContext = {
    businessId: principal.businessId,
    sourceId: input.sourceId,
    locationId: location.id,
    ...coverage,
  }
  const already = findSameFile(db, context, fileSha256, rawFileSha256)
  if (already) checkDeclaration(already, declaration)
  const classified = classify(db, context, parsed.lines)
  const rejections: RowRejection[] = [...parsed.rejections, ...classified.rejections].sort(
    (a, b) => a.rowNumber - b.rowNumber,
  )
  const counts = { ...countsOf(classified), rejected: rejections.length }
  const totals = totalsOf([...classified.accepted, ...classified.corrections])
  const at = now()
  const previewId = randomUUID()
  const expiresAt = new Date(at.getTime() + previewTtlMs).toISOString()
  run(db, "DELETE FROM import_preview WHERE expires_at < ?", new Date(at.getTime() - 86_400_000).toISOString())
  run(
    db,
    `INSERT INTO import_preview (id, business_id, source_id, location_id, created_by, file_sha256, schema_version,
     coverage_from, coverage_to_exclusive, includes_returns, lines_json, signature, counts_json, expected_json,
     created_at, expires_at, complete_coverage, blocked_days_json, raw_file_sha256)
     VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
    previewId,
    principal.businessId,
    input.sourceId,
    location.id,
    principal.personId,
    fileSha256,
    salesExportSchema,
    coverage.coverageFrom,
    coverage.coverageToExclusive,
    input.includesReturns ? 1 : 0,
    JSON.stringify(parsed.lines),
    signatureOf(classified),
    JSON.stringify(counts),
    JSON.stringify(totals),
    at.toISOString(),
    expiresAt,
    declaration.completeCoverage ? 1 : 0,
    JSON.stringify(blockedDays(parsed, classified, context)),
    rawFileSha256,
  )
  return {
    previewId,
    sourceId: input.sourceId,
    locationId: location.id,
    schemaVersion: salesExportSchema,
    fileSha256,
    ...declaration,
    counts,
    totals,
    rejections: rejections.slice(0, shownRejections),
    rejectionsTruncated: rejections.length > shownRejections,
    ignoredColumns: parsed.ignoredColumns,
    alreadyImportedBatchId: already?.id ?? null,
    expiresAt,
  }
}

type StoredDeclaration = {
  coverage_from: string
  coverage_to_exclusive: string
  includes_returns: number
  complete_coverage: number
}

function declarationOf(row: StoredDeclaration) {
  return {
    coverageFrom: row.coverage_from,
    coverageToExclusive: row.coverage_to_exclusive,
    includesReturns: row.includes_returns === 1,
    completeCoverage: row.complete_coverage === 1,
  }
}

function checkDeclaration(batch: BatchRow, declaration: ReturnType<typeof declarationOf>) {
  const saved = declarationOf(batch)
  allow(
    saved.coverageFrom === declaration.coverageFrom &&
      saved.coverageToExclusive === declaration.coverageToExclusive &&
      saved.includesReturns === declaration.includesReturns &&
      saved.completeCoverage === declaration.completeCoverage,
    409,
    "IMPORT_DECLARATION_CONFLICT",
  )
}

type BatchRow = StoredDeclaration & {
  id: string
  source_id: string
  location_id: string
  preview_id: string
  revision: number
  file_sha256: string
  counts_json: string
  totals_json: string
  committed_at: string
}
type PreviewRow = StoredDeclaration & {
  source_id: string
  location_id: string
  file_sha256: string
  raw_file_sha256: string | null
  blocked_days_json: string | null
  schema_version: string
  lines_json: string
  signature: string
  counts_json: string
  expected_json: string
  expires_at: string
}

/** Stored JSON was written by this module; parsing it back is the one documented cast. */
function receipt(row: BatchRow, replayed: boolean, fileSha256 = row.file_sha256) {
  return {
    batchId: row.id,
    previewId: row.preview_id,
    sourceId: row.source_id,
    locationId: row.location_id,
    revision: row.revision,
    fileSha256,
    ...declarationOf(row),
    counts: JSON.parse(row.counts_json) as Counts,
    totals: JSON.parse(row.totals_json) as Total[],
    committedAt: row.committed_at,
    replayed,
  }
}
export type Receipt = ReturnType<typeof receipt>

const batchColumns =
  "id, source_id, location_id, preview_id, revision, file_sha256, coverage_from, coverage_to_exclusive, " +
  "complete_coverage, includes_returns, counts_json, " +
  "totals_json, committed_at"

function findSameFile(
  db: Database,
  scope: Pick<ImportContext, "businessId" | "sourceId" | "locationId">,
  fileSha256: string,
  rawFileSha256: string | null,
) {
  return one<BatchRow>(
    db,
    `SELECT ${batchColumns} FROM import_batch WHERE business_id = ? AND source_id = ? AND location_id = ?
     AND file_sha256 IN (?, ?) ORDER BY file_sha256 = ? DESC LIMIT 1`,
    scope.businessId,
    scope.sourceId,
    scope.locationId,
    fileSha256,
    rawFileSha256,
    fileSha256,
  )
}

function insertFacts(
  db: Database,
  context: ImportContext,
  batchId: string,
  revision: number,
  classified: Classified,
) {
  const corrected = new Set(classified.corrections)
  const lines = [...classified.accepted, ...classified.corrections].sort((a, b) => a.rowNumber - b.rowNumber)
  for (const line of lines) {
    if (corrected.has(line)) {
      run(
        db,
        `UPDATE sales_fact SET superseded_revision = ? WHERE business_id = ? AND source_id = ? AND document_ref = ?
         AND line_ref = ? AND superseded_revision IS NULL`,
        revision,
        context.businessId,
        context.sourceId,
        line.documentRef,
        line.lineRef,
      )
    }
    run(
      db,
      `INSERT INTO sales_fact (business_id, source_id, location_id, batch_id, document_ref, document_revision, line_ref,
       kind, original_document_ref, original_line_ref, sku, business_date, currency, net_minor, revision)
       VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
      context.businessId,
      context.sourceId,
      context.locationId,
      batchId,
      line.documentRef,
      line.documentRevision,
      line.lineRef,
      line.kind,
      line.originalDocumentRef,
      line.originalLineRef,
      line.sku,
      line.businessDate,
      line.currency,
      line.netMinor,
      revision,
    )
  }
}

function reconcile(db: Database, batchId: string, expectedJson: string) {
  const canonical = (totals: Total[]) => totals.map((t) => `${t.currency}:${t.lines}:${t.netMinor}`).join("|")
  const actual = db
    .prepare(
      `SELECT currency, count(*) AS lines, sum(net_minor) AS netMinor FROM sales_fact WHERE batch_id = ?
       GROUP BY currency ORDER BY currency`,
    )
    .all(batchId) as Total[]
  if (canonical(actual) !== canonical(JSON.parse(expectedJson) as Total[])) throw new ReconciliationError()
}

function commitLocked(db: Database, principal: Principal, previewId: string, now: Clock): Receipt {
  const businessId = principal.businessId
  const replay = one<BatchRow>(
    db,
    `SELECT ${batchColumns} FROM import_batch WHERE preview_id = ? AND business_id = ? AND committed_by = ?`,
    previewId,
    businessId,
    principal.personId,
  )
  if (replay) {
    readableLocation(db, principal, replay.location_id)
    return receipt(replay, true)
  }
  const preview = one<PreviewRow>(
    db,
    "SELECT * FROM import_preview WHERE id = ? AND business_id = ? AND created_by = ?",
    previewId,
    businessId,
    principal.personId,
  )
  allow(preview, 404, "PREVIEW_UNAVAILABLE")
  allow(preview.expires_at > now().toISOString(), 410, "PREVIEW_EXPIRED")
  // V1 pending previews lack the evidence needed for the current confirmation.
  allow(preview.blocked_days_json !== null, 409, "PREVIEW_STALE")
  readableLocation(db, principal, preview.location_id)
  const context: ImportContext = {
    businessId,
    sourceId: preview.source_id,
    locationId: preview.location_id,
    coverageFrom: preview.coverage_from,
    coverageToExclusive: preview.coverage_to_exclusive,
  }
  const sameFile = findSameFile(db, context, preview.file_sha256, preview.raw_file_sha256)
  if (sameFile) {
    checkDeclaration(sameFile, declarationOf(preview))
    return receipt(sameFile, true, preview.file_sha256)
  }
  const classified = classify(db, context, JSON.parse(preview.lines_json) as SalesLine[])
  allow(signatureOf(classified) === preview.signature, 409, "PREVIEW_STALE")
  const prior =
    one<{ r: number }>(db, "SELECT current_revision AS r FROM business WHERE id = ?", businessId)?.r ?? 0
  const revision = prior + 1
  const batchId = randomUUID()
  run(
    db,
    `INSERT INTO import_batch (id, business_id, source_id, location_id, preview_id, file_sha256, schema_version,
     coverage_from, coverage_to_exclusive, includes_returns, counts_json, totals_json, revision, committed_by,
     committed_at, complete_coverage, blocked_days_json) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
    batchId,
    businessId,
    preview.source_id,
    preview.location_id,
    previewId,
    preview.file_sha256,
    preview.schema_version,
    preview.coverage_from,
    preview.coverage_to_exclusive,
    preview.includes_returns,
    preview.counts_json,
    preview.expected_json,
    revision,
    principal.personId,
    now().toISOString(),
    preview.complete_coverage,
    preview.blocked_days_json,
  )
  insertFacts(db, context, batchId, revision, classified)
  reconcile(db, batchId, preview.expected_json)
  const advanced = run(
    db,
    "UPDATE business SET current_revision = ? WHERE id = ? AND current_revision = ?",
    revision,
    businessId,
    prior,
  )
  allow(advanced.changes === 1, 409, "REVISION_CONFLICT")
  audit(
    db,
    { businessId, actorId: principal.personId, action: "import.commit", target: batchId, result: "ok" },
    now,
  )
  const committed = one<BatchRow>(db, `SELECT ${batchColumns} FROM import_batch WHERE id = ?`, batchId)
  allow(committed, 500, "COMMIT_UNREADABLE")
  return receipt(committed, false)
}

/**
 * Commits a previewed batch atomically: facts, coverage, reconciliation and the visible revision change
 * together. Any failure leaves the previous snapshot visible. Repeating the commit returns the receipt.
 */
export function commitImport(db: Database, principal: Principal, previewId: string, now: Clock): Receipt {
  requireRole(principal, "owner")
  try {
    return transact(db, () => commitLocked(db, principal, previewId, now))
  } catch (error) {
    if (!(error instanceof ReconciliationError)) throw error
    audit(
      db,
      {
        businessId: principal.businessId,
        actorId: principal.personId,
        action: "import.commit",
        target: previewId,
        result: "reconciliation_failed",
      },
      now,
    )
    throw new Failure(500, "RECONCILIATION_FAILED")
  }
}
