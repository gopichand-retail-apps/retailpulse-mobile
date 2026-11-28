export type FieldError = { field: string; reason: string }

/** A deliberate, client-safe failure. The code is stable; the HTTP layer adds the correlation ID. */
export class Failure extends Error {
  readonly status: number
  readonly code: string
  readonly fieldErrors: FieldError[] | undefined

  constructor(status: number, code: string, fieldErrors?: FieldError[]) {
    super(code)
    this.status = status
    this.code = code
    this.fieldErrors = fieldErrors
  }
}

export function allow(condition: unknown, status: number, code: string): asserts condition {
  if (!condition) throw new Failure(status, code)
}
