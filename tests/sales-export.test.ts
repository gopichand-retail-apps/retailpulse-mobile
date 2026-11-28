import assert from "node:assert/strict"
import { describe, test } from "node:test"
import { Failure } from "../server/failure.ts"
import { parseSalesExport } from "../server/ingest/sales-export.ts"

const header =
  "document_id,document_revision,line_id,line_type,location_code,business_date,sku,currency,net_amount_minor," +
  "amount_basis,original_document_id,original_line_id"

function csv(...rows: string[]) {
  return [header, ...rows].join("\n")
}

describe("sales_export.v1 parsing", () => {
  test("normalizes a sale and a signed return that references its original line", () => {
    const parsed = parseSalesExport(
      csv(
        "D1001,1,L1,sale,S01,2026-11-02,SKU-1,USD,1000,net_ex_tax,,",
        "R2001,1,L1,return,S01,2026-11-03,SKU-1,USD,-200,net_ex_tax,D1001,L1",
      ),
      { locationCode: "S01" },
    )
    assert.deepEqual(parsed.rejections, [])
    assert.equal(parsed.totalRows, 2)
    assert.deepEqual(parsed.lines, [
      {
        rowNumber: 2,
        documentRef: "D1001",
        documentRevision: 1,
        lineRef: "L1",
        kind: "sale",
        businessDate: "2026-11-02",
        sku: "SKU-1",
        currency: "USD",
        netMinor: 1000,
        originalDocumentRef: null,
        originalLineRef: null,
      },
      {
        rowNumber: 3,
        documentRef: "R2001",
        documentRevision: 1,
        lineRef: "L1",
        kind: "return",
        businessDate: "2026-11-03",
        sku: "SKU-1",
        currency: "USD",
        netMinor: -200,
        originalDocumentRef: "D1001",
        originalLineRef: "L1",
      },
    ])
  })

  test("ignores columns outside the contract and never carries their values", () => {
    const text = `${header},customer_email\nD1,1,L1,sale,S01,2026-11-02,SKU-1,USD,10,net_ex_tax,,,jo@example.test`
    const parsed = parseSalesExport(text, { locationCode: "S01" })
    assert.deepEqual(parsed.ignoredColumns, ["customer_email"])
    assert.equal(JSON.stringify(parsed).includes("jo@example.test"), false)
    assert.equal(parsed.lines.length, 1)
  })

  test("rejects rows by stable reason without echoing values", () => {
    const parsed = parseSalesExport(
      csv(
        "D1,1,L1,sale,S01,2026-11-02,SKU-1,USD,1000,gross_inc_tax,,",
        "D2,1,L1,return,S01,2026-11-02,SKU-1,USD,200,net_ex_tax,D1,L1",
        "D3,1,L1,sale,S01,2026-11-02,SKU-1,USD,-5,net_ex_tax,,",
        "D4,1,L1,return,S01,2026-11-02,SKU-1,USD,-5,net_ex_tax,,",
        "D5,1,L1,sale,S01,2026-02-30,SKU-1,USD,5,net_ex_tax,,",
        "D6,1,L1,sale,S02,2026-11-02,SKU-1,USD,5,net_ex_tax,,",
        "D7,1,L1,sale,S01,2026-11-02,SKU-1,usd,5,net_ex_tax,,",
        "D8,1,L1,sale,S01,2026-11-02,SKU-1,USD,12.5,net_ex_tax,,",
        "D9,1,L1,sale,S01,2026-11-02,=HYPERLINK(1),USD,5,net_ex_tax,,",
        "D10,0,L1,sale,S01,2026-11-02,SKU-1,USD,5,net_ex_tax,,",
        "D11,1,L1,refund,S01,2026-11-02,SKU-1,USD,5,net_ex_tax,,",
        "D12,1,L1,sale,S01,2026-11-02,SKU-1,USD,5,net_ex_tax,D1,L1",
        "D13,1,L1,sale,S01,2026-11-02,SKU-1,USD,100000000001,net_ex_tax,,",
        "D14,1,L1,sale,S01,2026-11-02,SKU-1,USD,5,net_ex_tax",
      ),
      { locationCode: "S01" },
    )
    assert.deepEqual(parsed.lines, [])
    assert.deepEqual(parsed.rejections, [
      { rowNumber: 2, reason: "incompatible_basis", field: "amount_basis" },
      { rowNumber: 3, reason: "sign_mismatch", field: "net_amount_minor" },
      { rowNumber: 4, reason: "sign_mismatch", field: "net_amount_minor" },
      { rowNumber: 5, reason: "original_required", field: "original_line_id" },
      { rowNumber: 6, reason: "invalid_date", field: "business_date" },
      { rowNumber: 7, reason: "location_mismatch", field: "location_code" },
      { rowNumber: 8, reason: "invalid_currency", field: "currency" },
      { rowNumber: 9, reason: "invalid_amount", field: "net_amount_minor" },
      { rowNumber: 10, reason: "invalid_reference", field: "sku" },
      { rowNumber: 11, reason: "invalid_revision", field: "document_revision" },
      { rowNumber: 12, reason: "invalid_line_type", field: "line_type" },
      { rowNumber: 13, reason: "unexpected_original", field: "original_line_id" },
      { rowNumber: 14, reason: "invalid_amount", field: "net_amount_minor" },
      { rowNumber: 15, reason: "column_count", field: "row" },
    ])
    assert.equal(JSON.stringify(parsed.rejections).includes("HYPERLINK"), false)
  })

  test("reads quoted fields, CRLF endings, a UTF-8 BOM and skips blank lines", () => {
    const text = `﻿${header}\r\n"D,1",1,L1,sale,S01,2026-11-02,"SKU-1",USD,7,net_ex_tax,,\r\n\r\n`
    const parsed = parseSalesExport(text, { locationCode: "S01" })
    assert.deepEqual(parsed.rejections, [{ rowNumber: 2, reason: "invalid_reference", field: "document_id" }])
    const quoted = parseSalesExport(`${header}\n"D""2",1,L1,sale,S01,2026-11-02,SKU-1,USD,7,net_ex_tax,,`, {
      locationCode: "S01",
    })
    assert.deepEqual(quoted.rejections, [{ rowNumber: 2, reason: "invalid_reference", field: "document_id" }])
    const plain = parseSalesExport(`${header}\r\n"D2",1,L1,sale,S01,2026-11-02,"SKU-1",USD,7,net_ex_tax,,\r\n`, {
      locationCode: "S01",
    })
    assert.equal(plain.lines[0]?.documentRef, "D2")
    assert.equal(plain.lines[0]?.sku, "SKU-1")
  })

  test("refuses a file whose header lacks a contract column", () => {
    assert.throws(
      () => parseSalesExport("document_id,line_id\nD1,L1", { locationCode: "S01" }),
      (error: unknown) =>
        error instanceof Failure && error.status === 422 && error.code === "EXPORT_HEADER_INVALID",
    )
  })

  test("refuses unterminated quotes and files above the row limit", () => {
    assert.throws(
      () =>
        parseSalesExport(csv('"D1,1,L1,sale,S01,2026-11-02,SKU-1,USD,5,net_ex_tax,,'), { locationCode: "S01" }),
      (error: unknown) => error instanceof Failure && error.code === "EXPORT_MALFORMED",
    )
    const rows = Array.from({ length: 4 }, (_, i) => `D${i},1,L1,sale,S01,2026-11-02,SKU-1,USD,5,net_ex_tax,,`)
    assert.throws(
      () => parseSalesExport(csv(...rows), { locationCode: "S01", maxRows: 3 }),
      (error: unknown) => error instanceof Failure && error.status === 413 && error.code === "EXPORT_TOO_LARGE",
    )
  })
})
