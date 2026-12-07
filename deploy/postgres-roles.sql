-- Run as the migration owner after migrate. The operator creates the login roles
-- with protected credentials before applying these grants.
BEGIN;
REVOKE ALL ON SCHEMA retailpulse FROM PUBLIC;
GRANT USAGE ON SCHEMA retailpulse TO retailpulse_runtime;
GRANT SELECT ON retailpulse.schema_migrations, retailpulse.server_secret,
  retailpulse.business, retailpulse.location, retailpulse.location_grant,
  retailpulse.staff_identity, retailpulse.data_source, retailpulse.import_preview,
  retailpulse.import_batch, retailpulse.sales_fact, retailpulse.report_snapshot,
  retailpulse.import_receipt_alias TO retailpulse_runtime;
GRANT SELECT (id, business_id, display_name, role, disabled_at) ON retailpulse.person TO retailpulse_runtime;
GRANT INSERT ON retailpulse.location, retailpulse.import_preview, retailpulse.import_batch,
  retailpulse.sales_fact, retailpulse.report_snapshot, retailpulse.import_receipt_alias,
  retailpulse.audit_event TO retailpulse_runtime;
GRANT UPDATE (current_revision) ON retailpulse.business TO retailpulse_runtime;
GRANT UPDATE (superseded_revision) ON retailpulse.sales_fact TO retailpulse_runtime;
GRANT UPDATE (revoked_at) ON retailpulse.location_grant TO retailpulse_runtime;
GRANT DELETE ON retailpulse.import_preview, retailpulse.report_snapshot TO retailpulse_runtime;
GRANT USAGE ON SEQUENCE retailpulse.sales_fact_id_seq, retailpulse.audit_event_id_seq TO retailpulse_runtime;
COMMIT;
