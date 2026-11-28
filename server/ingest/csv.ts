import { Failure } from "../failure.ts"

export type CsvRecord = { rowNumber: number; fields: string[] }

const maxFieldLength = 256
const maxColumns = 32

/**
 * Minimal RFC 4180 reader with hard bounds. Row numbers count physical records with the header as row 1,
 * so they match spreadsheet row numbers that an owner sees. Blank records are skipped but still counted.
 */
export function readCsv(text: string, maxRecords: number): CsvRecord[] {
  const source = text.startsWith("﻿") ? text.slice(1) : text
  const records: CsvRecord[] = []
  let fields: string[] = []
  let field = ""
  let quoted = false
  let afterQuote = false
  let rowNumber = 1

  const malformed = () => new Failure(422, "EXPORT_MALFORMED", [{ field: "row", reason: `row ${rowNumber}` }])
  const pushField = () => {
    if (field.length > maxFieldLength || fields.length >= maxColumns) throw malformed()
    fields.push(field)
    field = ""
    afterQuote = false
  }
  const pushRecord = () => {
    pushField()
    const blank = fields.length === 1 && fields[0] === ""
    if (!blank) {
      if (records.length >= maxRecords) throw new Failure(413, "EXPORT_TOO_LARGE")
      records.push({ rowNumber, fields })
    }
    fields = []
    rowNumber++
  }

  for (let i = 0; i < source.length; i++) {
    const char = source[i]
    if (quoted) {
      if (char !== '"') field += char
      else if (source[i + 1] === '"') {
        field += '"'
        i++
      } else {
        quoted = false
        afterQuote = true
      }
    } else if (char === ",") pushField()
    else if (char === "\n" || char === "\r") {
      if (char === "\r" && source[i + 1] === "\n") i++
      pushRecord()
    } else if (char === '"' && field === "" && !afterQuote) quoted = true
    else if (char === '"' || afterQuote) throw malformed()
    else field += char
  }
  if (quoted) throw malformed()
  if (field !== "" || fields.length > 0 || afterQuote) pushRecord()
  return records
}
