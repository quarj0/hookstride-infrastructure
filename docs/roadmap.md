# Acceptance checklist

- [x] Record verified production PostgreSQL configuration, role and network TLS baseline.
- [x] Record backup operator and daily archive command.
- [x] Add opt-in fresh Ubuntu/Coolify bootstrap and application revision operator build.
- [x] Add offline-from-primary R2 restore workflow and structural verification utility.
- [x] Add portable Neon daily sync service, endpoint pinning, promotion block and heartbeat.
- [x] Document planned migration, outage restore, fencing and application/Coolify recovery procedure.
- [ ] CI execution and independent review.
- [ ] Disposable Ubuntu 24.04 host bootstrap and complete end-to-end restore drill.
- [x] Add guarded fresh database role creation and effective permission audit.
- [x] Add opt-in source-pinned alternative backup scheduler.
- [ ] Automate version-specific Coolify configuration export/restore and certificate/resource creation.
- [ ] Signed backup manifest and backup-time sequence/row verification.
- [ ] Rehearse production/staging deployments without real deliveries or payments.
- [ ] Confirm independent recovery key custody, remote retention and weekly recovery automation.
- [ ] Measure recovery time and validate cutover/reconciliation.
- [ ] Configure an independent CI runner if hosted Actions billing prevents checks.

The live daily Neon sync is already working; this repository implementation has not been installed on production. No automatic failover or live application merge.
