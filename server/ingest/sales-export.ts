import { Failure } from "../failure.ts"
import { readCsv } from "./csv.ts"

export const salesExportSchema = "sales_export.v1"

/** Contract columns, in documented order. Any other column is ignored and only its name is reported. */
const columns = [
  "document_id",
  "document_revision",
  "line_id",
  "line_type",
  "location_code",
  "business_date",
  "sku",
  "currency",
  "net_amount_minor",
  "amount_basis",
  "original_document_id",
  "original_line_id",
] as const
type Column = (typeof columns)[number]

export type SalesLine = {
  rowNumber: number
  documentRef: string
  documentRevision: number
  lineRef: string
  kind: "sale" | "return"
  businessDate: string
  sku: string
  currency: string
  netMinor: number
  originalDocumentRef: string | null
  originalLineRef: string | null
}

export type RejectionReason =
  | "column_count"
  | "invalid_reference"
  | "invalid_revision"
  | "invalid_line_type"
  | "location_mismatch"
  | "invalid_date"
  | "invalid_currency"
  | "invalid_amount"
  | "incompatible_basis"
  | "original_required"
  | "unexpected_original"
  | "sign_mismatch"
  | "outside_coverage"
  | "duplicate_conflict"
  | "changed_payload"
  | "stale_revision"
  | "unmapped_original"

export type RowRejection = { rowNumber: number; reason: RejectionReason; field: string }

export type ParsedExport = {
  lines: SalesLine[]
  rejections: RowRejection[]
  rejectedDates: (string | null)[]
  ignoredColumns: string[]
  totalRows: number
}

/** Largest accepted absolute line amount in minor units; keeps 5,000-row sums exact in IEEE doubles. */
export const maxLineMinor = 100_000_000_000
const reference = /^[A-Za-z0-9][A-Za-z0-9._:/-]{0,63}$/
const currencyCode = /^[A-Z]{3}$/
const integer = /^-?(0|[1-9][0-9]{0,11})$/

export function isLocalDate(value: string): boolean {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value)
  if (!match) return false
  const [year, month, day] = [Number(match[1]), Number(match[2]), Number(match[3])]
  const date = new Date(Date.UTC(year, month - 1, day))
  return date.getUTCFullYear() === year && date.getUTCMonth() === month - 1 && date.getUTCDate() === day
}

function headerIndex(header: string[]): { index: Map<Column, number>; ignored: string[] } {
  const index = new Map<Column, number>()
  const ignored: string[] = []
  const problems: { field: string; reason: string }[] = []
  header.forEach((raw, position) => {
    const name = raw.trim()
    const column = columns.find((candidate) => candidate === name)
    if (!column) ignored.push(/^[A-Za-z0-9_ -]{1,64}$/.test(name) ? name : "(unnamed)")
    else if (index.has(column)) problems.push({ field: column, reason: "duplicate_column" })
    else index.set(column, position)
  })
  for (const column of columns) if (!index.has(column)) problems.push({ field: column, reason: "missing_column" })
  if (problems.length) throw new Failure(422, "EXPORT_HEADER_INVALID", problems)
  return { index, ignored }
}

type Check = { reason: RejectionReason; field: Column | "row" } | SalesLine

function checkRow(values: (column: Column) => string, rowNumber: number, locationCode: string): Check {
  const documentRef = values("document_id")
  if (!reference.test(documentRef)) return { reason: "invalid_reference", field: "document_id" }
  const revisionText = values("document_revision")
  const documentRevision = Number(revisionText)
  if (!/^[1-9][0-9]{0,5}$/.test(revisionText)) return { reason: "invalid_revision", field: "document_revision" }
  const lineRef = values("line_id")
  if (!reference.test(lineRef)) return { reason: "invalid_reference", field: "line_id" }
  const kind = values("line_type")
  if (kind !== "sale" && kind !== "return") return { reason: "invalid_line_type", field: "line_type" }
  if (values("location_code") !== locationCode) return { reason: "location_mismatch", field: "location_code" }
  const businessDate = values("business_date")
  if (!isLocalDate(businessDate)) return { reason: "invalid_date", field: "business_date" }
  const sku = values("sku")
  if (!reference.test(sku)) return { reason: "invalid_reference", field: "sku" }
  const currency = values("currency")
  if (!currencyCode.test(currency)) return { reason: "invalid_currency", field: "currency" }
  const amountText = values("net_amount_minor")
  const netMinor = Number(amountText)
  if (!integer.test(amountText) || Math.abs(netMinor) > maxLineMinor) {
    return { reason: "invalid_amount", field: "net_amount_minor" }
  }
  if (values("amount_basis") !== "net_ex_tax") return { reason: "incompatible_basis", field: "amount_basis" }
  const originalDocument = values("original_document_id")
  const originalLine = values("original_line_id")
  if (kind === "sale" && (originalDocument || originalLine)) {
    return { reason: "unexpected_original", field: "original_line_id" }
  }
  if (kind === "return" && !(reference.test(originalDocument) && reference.test(originalLine))) {
    return { reason: "original_required", field: "original_line_id" }
  }
  if ((kind === "sale" && netMinor < 0) || (kind === "return" && netMinor > 0)) {
    return { reason: "sign_mismatch", field: "net_amount_minor" }
  }
  return {
    rowNumber,
    documentRef,
    documentRevision,
    lineRef,
    kind,
    businessDate,
    sku,
    currency,
    netMinor: netMinor === 0 ? 0 : netMinor,
    originalDocumentRef: kind === "return" ? originalDocument : null,
    originalLineRef: kind === "return" ? originalLine : null,
  }
}

/**
 * Maps the sales_export.v1 basis exactly once: amounts are after discounts, excluding tax and delivery;
 * sales are non-negative and approved returns are non-positive with a reference to the original line.
 */
export function parseSalesExport(text: string, options: { locationCode: string; maxRows?: number }): ParsedExport {
  const maxRows = options.maxRows ?? 5000
  const records = readCsv(text, maxRows + 1)
  const [head, ...rows] = records
  if (!head) throw new Failure(422, "EXPORT_HEADER_INVALID", [{ field: "header", reason: "missing_header" }])
  if (rows.length > maxRows) throw new Failure(413, "EXPORT_TOO_LARGE")
  const { index, ignored } = headerIndex(head.fields)
  const lines: SalesLine[] = []
  const rejections: RowRejection[] = []
  const rejectedDates: (string | null)[] = []
  for (const row of rows) {
    if (row.fields.length !== head.fields.length) {
      rejections.push({ rowNumber: row.rowNumber, reason: "column_count", field: "row" })
      rejectedDates.push(null)
      continue
    }
    const value = (column: Column) => (row.fields[index.get(column) ?? -1] ?? "").trim()
    const result = checkRow(value, row.rowNumber, options.locationCode)
    if ("reason" in result) {
      rejections.push({ rowNumber: row.rowNumber, ...result })
      const date = value("business_date")
      rejectedDates.push(isLocalDate(date) ? date : null)
    } else lines.push(result)
  }
  return { lines, rejections, rejectedDates, ignoredColumns: ignored, totalRows: rows.length }
}
