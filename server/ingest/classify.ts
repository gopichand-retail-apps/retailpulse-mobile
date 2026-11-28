import { type Database, one } from "../db.ts"
import type { RejectionReason, RowRejection, SalesLine } from "./sales-export.ts"

export type ImportContext = {
  businessId: string
  sourceId: string
  locationId: string
  coverageFrom: string
  coverageToExclusive: string
}

export type Classified = {
  accepted: SalesLine[]
  corrections: SalesLine[]
  duplicates: number
  rejections: RowRejection[]
}

type Fact = {
  document_revision: number
  kind: string
  business_date: string
  sku: string
  currency: string
  net_minor: number
  original_document_ref: string | null
  original_line_ref: string | null
  location_id: string
}

type Outcome = "accepted" | "correction" | "duplicate" | { reason: RejectionReason; field: string }

const factColumns =
  "document_revision, kind, business_date, sku, currency, net_minor, original_document_ref, original_line_ref, location_id"

function samePayload(line: SalesLine, fact: Fact, locationId: string) {
  return (
    fact.kind === line.kind &&
    fact.business_date === line.businessDate &&
    fact.sku === line.sku &&
    fact.currency === line.currency &&
    fact.net_minor === line.netMinor &&
    fact.original_document_ref === line.originalDocumentRef &&
    fact.original_line_ref === line.originalLineRef &&
    fact.location_id === locationId
  )
}

function asFact(line: SalesLine, locationId: string): Fact {
  return {
    document_revision: line.documentRevision,
    kind: line.kind,
    business_date: line.businessDate,
    sku: line.sku,
    currency: line.currency,
    net_minor: line.netMinor,
    original_document_ref: line.originalDocumentRef,
    original_line_ref: line.originalLineRef,
    location_id: locationId,
  }
}

/**
 * Classifies normalized lines against committed facts and earlier lines of the same file. Deterministic for
 * the same inputs and database revision, so a commit can re-run it inside its write transaction.
 */
export function classify(db: Database, context: ImportContext, lines: SalesLine[]): Classified {
  const result: Classified = { accepted: [], corrections: [], duplicates: 0, rejections: [] }
  const seenEvents = new Map<string, SalesLine>()
  const seenKeys = new Set<string>()
  const fileSales = new Map<string, SalesLine>()
  const factFor = (document: string, line: string, current: boolean, revision?: number) =>
    one<Fact>(
      db,
      `SELECT ${factColumns} FROM sales_fact WHERE business_id = ? AND source_id = ? AND document_ref = ?
       AND line_ref = ? AND ${current ? "superseded_revision IS NULL" : "document_revision = ?"}`,
      context.businessId,
      context.sourceId,
      document,
      line,
      ...(current ? [] : [revision ?? 0]),
    )

  const decide = (line: SalesLine): Outcome => {
    if (line.businessDate < context.coverageFrom || line.businessDate >= context.coverageToExclusive) {
      return { reason: "outside_coverage", field: "business_date" }
    }
    const key = `${line.documentRef}\u0000${line.lineRef}`
    const prior = seenEvents.get(`${key}\u0000${line.documentRevision}`)
    if (prior) {
      return samePayload(line, asFact(prior, context.locationId), context.locationId)
        ? "duplicate"
        : { reason: "duplicate_conflict", field: "row" }
    }
    if (seenKeys.has(key)) return { reason: "duplicate_conflict", field: "document_revision" }
    const recorded = factFor(line.documentRef, line.lineRef, false, line.documentRevision)
    if (recorded) {
      return samePayload(line, recorded, context.locationId)
        ? "duplicate"
        : { reason: "changed_payload", field: "row" }
    }
    const current = factFor(line.documentRef, line.lineRef, true)
    if (current && current.document_revision > line.documentRevision) {
      return { reason: "stale_revision", field: "document_revision" }
    }
    if (line.kind === "return") {
      const originalKey = `${line.originalDocumentRef}\u0000${line.originalLineRef}`
      const inFile = fileSales.get(originalKey)
      const original = inFile
        ? asFact(inFile, context.locationId)
        : factFor(line.originalDocumentRef ?? "", line.originalLineRef ?? "", true)
      if (original?.kind !== "sale") return { reason: "unmapped_original", field: "original_line_id" }
      if (original.currency !== line.currency) return { reason: "invalid_currency", field: "currency" }
    }
    if (current && current.location_id !== context.locationId) {
      return { reason: "location_mismatch", field: "location_code" }
    }
    return current ? "correction" : "accepted"
  }

  for (const line of lines) {
    const outcome = decide(line)
    const key = `${line.documentRef}\u0000${line.lineRef}`
    if (typeof outcome === "object") {
      result.rejections.push({ rowNumber: line.rowNumber, ...outcome })
      continue
    }
    seenEvents.set(`${key}\u0000${line.documentRevision}`, line)
    seenKeys.add(key)
    if (outcome === "duplicate") result.duplicates++
    else {
      result[outcome === "accepted" ? "accepted" : "corrections"].push(line)
      if (line.kind === "sale") fileSales.set(key, line)
    }
  }
  return result
}

/** Row-level outcome fingerprint; a commit refuses to proceed when it differs from the owner's preview. */
export function signatureOf(classified: Classified): string {
  return JSON.stringify({
    accepted: classified.accepted.map((line) => line.rowNumber),
    corrections: classified.corrections.map((line) => line.rowNumber),
    duplicates: classified.duplicates,
    rejections: classified.rejections.map((entry) => [entry.rowNumber, entry.reason]),
  })
}
