import { randomBytes } from "node:crypto"
import type { DatabaseSync } from "node:sqlite"
import { sqliteOne as one } from "./db.ts"

/**
 * Versioned, forward-only migrations. Each entry runs once inside one transaction. Never edit an applied
 * entry; add a new version instead (expand, backfill, then contract in a later release).
 */
export const migrations: { version: number; sql: string }[] = [
  {
    version: 1,
    sql: `
CREATE TABLE server_secret (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  cursor_key BLOB NOT NULL CHECK (length(cursor_key) = 32)
);
CREATE TABLE business (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  current_revision INTEGER NOT NULL DEFAULT 0 CHECK (current_revision >= 0),
  created_at TEXT NOT NULL
);
CREATE TABLE location (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  code TEXT NOT NULL,
  name TEXT NOT NULL,
  time_zone TEXT NOT NULL,
  currency TEXT NOT NULL CHECK (length(currency) = 3),
  created_at TEXT NOT NULL,
  UNIQUE (business_id, code)
);
CREATE TABLE person (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  login TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('owner', 'location_manager', 'restricted_viewer')),
  password_hash TEXT NOT NULL,
  created_at TEXT NOT NULL,
  disabled_at TEXT
);
CREATE TABLE location_grant (
  person_id TEXT NOT NULL REFERENCES person(id),
  location_id TEXT NOT NULL REFERENCES location(id),
  granted_at TEXT NOT NULL,
  revoked_at TEXT,
  PRIMARY KEY (person_id, location_id)
);
CREATE TABLE session (
  digest TEXT PRIMARY KEY,
  person_id TEXT NOT NULL REFERENCES person(id),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  last_seen_at TEXT NOT NULL
);
CREATE INDEX session_person ON session(person_id);
CREATE TABLE data_source (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  kind TEXT NOT NULL CHECK (kind IN ('sales_export_v1')),
  name TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (business_id, name)
);
CREATE TABLE import_preview (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  source_id TEXT NOT NULL REFERENCES data_source(id),
  location_id TEXT NOT NULL REFERENCES location(id),
  created_by TEXT NOT NULL REFERENCES person(id),
  file_sha256 TEXT NOT NULL,
  schema_version TEXT NOT NULL,
  coverage_from TEXT NOT NULL,
  coverage_to_exclusive TEXT NOT NULL,
  includes_returns INTEGER NOT NULL CHECK (includes_returns IN (0, 1)),
  lines_json TEXT NOT NULL,
  signature TEXT NOT NULL,
  counts_json TEXT NOT NULL,
  expected_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);
CREATE TABLE import_batch (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  source_id TEXT NOT NULL REFERENCES data_source(id),
  location_id TEXT NOT NULL REFERENCES location(id),
  preview_id TEXT NOT NULL UNIQUE,
  file_sha256 TEXT NOT NULL,
  schema_version TEXT NOT NULL,
  coverage_from TEXT NOT NULL,
  coverage_to_exclusive TEXT NOT NULL CHECK (coverage_to_exclusive > coverage_from),
  includes_returns INTEGER NOT NULL CHECK (includes_returns IN (0, 1)),
  counts_json TEXT NOT NULL,
  totals_json TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK (revision > 0),
  committed_by TEXT NOT NULL REFERENCES person(id),
  committed_at TEXT NOT NULL,
  UNIQUE (business_id, source_id, location_id, file_sha256),
  UNIQUE (business_id, revision)
);
CREATE INDEX import_batch_coverage ON import_batch(location_id, coverage_from, coverage_to_exclusive);
CREATE TABLE sales_fact (
  id INTEGER PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  source_id TEXT NOT NULL REFERENCES data_source(id),
  location_id TEXT NOT NULL REFERENCES location(id),
  batch_id TEXT NOT NULL REFERENCES import_batch(id),
  document_ref TEXT NOT NULL,
  document_revision INTEGER NOT NULL CHECK (document_revision > 0),
  line_ref TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('sale', 'return')),
  original_document_ref TEXT,
  original_line_ref TEXT,
  sku TEXT NOT NULL,
  business_date TEXT NOT NULL,
  currency TEXT NOT NULL CHECK (length(currency) = 3),
  net_minor INTEGER NOT NULL,
  revision INTEGER NOT NULL CHECK (revision > 0),
  superseded_revision INTEGER CHECK (superseded_revision IS NULL OR superseded_revision > revision),
  CHECK (
    (kind = 'sale' AND net_minor >= 0 AND original_line_ref IS NULL AND original_document_ref IS NULL) OR
    (kind = 'return' AND net_minor <= 0 AND original_line_ref IS NOT NULL AND original_document_ref IS NOT NULL)
  ),
  UNIQUE (business_id, source_id, document_ref, line_ref, document_revision)
);
CREATE UNIQUE INDEX sales_fact_current
  ON sales_fact(business_id, source_id, document_ref, line_ref) WHERE superseded_revision IS NULL;
CREATE INDEX sales_fact_report ON sales_fact(location_id, business_date, currency);
CREATE INDEX sales_fact_batch ON sales_fact(batch_id);
CREATE TABLE report_snapshot (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES business(id),
  person_id TEXT NOT NULL REFERENCES person(id),
  location_id TEXT NOT NULL REFERENCES location(id),
  metric TEXT NOT NULL CHECK (metric IN ('net_sales')),
  formula_version INTEGER NOT NULL,
  from_local TEXT NOT NULL,
  to_local_exclusive TEXT NOT NULL,
  currency TEXT,
  revision INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);
CREATE INDEX report_snapshot_expiry ON report_snapshot(expires_at);
CREATE TABLE audit_event (
  id INTEGER PRIMARY KEY,
  business_id TEXT,
  actor_id TEXT,
  action TEXT NOT NULL,
  target TEXT,
  result TEXT NOT NULL,
  correlation_id TEXT,
  at TEXT NOT NULL
);
`,
  },
  {
    version: 2,
    sql: `
ALTER TABLE import_preview ADD COLUMN complete_coverage INTEGER NOT NULL DEFAULT 0 CHECK (complete_coverage IN (0, 1));
ALTER TABLE import_preview ADD COLUMN blocked_days_json TEXT;
ALTER TABLE import_preview ADD COLUMN raw_file_sha256 TEXT;
ALTER TABLE import_batch ADD COLUMN complete_coverage INTEGER NOT NULL DEFAULT 0 CHECK (complete_coverage IN (0, 1));
ALTER TABLE import_batch ADD COLUMN blocked_days_json TEXT;
`,
  },
  {
    version: 3,
    sql: `
CREATE TABLE import_receipt_alias (
  preview_id TEXT PRIMARY KEY,
  batch_id TEXT NOT NULL REFERENCES import_batch(id),
  person_id TEXT NOT NULL REFERENCES person(id),
  file_sha256 TEXT NOT NULL
);
`,
  },
  {
    version: 4,
    sql: `
CREATE TABLE staff_identity (
  issuer TEXT NOT NULL,
  subject TEXT NOT NULL,
  person_id TEXT NOT NULL UNIQUE REFERENCES person(id),
  linked_at TEXT NOT NULL,
  revoked_at TEXT,
  PRIMARY KEY (issuer, subject)
);
`,
  },
]

export const schemaVersion = migrations.length

export function currentSchemaVersion(db: DatabaseSync): number {
  const exists = one<{ n: number }>(
    db,
    "SELECT count(*) AS n FROM sqlite_master WHERE type='table' AND name='schema_migrations'",
  )
  if (!exists?.n) return 0
  return one<{ v: number }>(db, "SELECT coalesce(max(version), 0) AS v FROM schema_migrations")?.v ?? 0
}

export function migrate(db: DatabaseSync, now: () => Date = () => new Date()): number {
  db.exec("CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)")
  const applied = currentSchemaVersion(db)
  if (applied > schemaVersion)
    throw new Error(`Database schema ${applied} is newer than this service (${schemaVersion}).`)
  for (const migration of migrations.filter((entry) => entry.version > applied)) {
    db.exec("BEGIN IMMEDIATE")
    try {
      db.exec(migration.sql)
      if (migration.version === 1)
        db.prepare("INSERT INTO server_secret (id, cursor_key) VALUES (1, ?)").run(randomBytes(32))
      db.prepare("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)").run(
        migration.version,
        now().toISOString(),
      )
      db.exec("COMMIT")
    } catch (error) {
      db.exec("ROLLBACK")
      throw error
    }
  }
  return schemaVersion
}
