# Acceptance checklist

- [x] Record verified production PostgreSQL configuration, role and network TLS baseline.
- [x] Record backup operator and daily archive command.
- [x] Add opt-in fresh Ubuntu/Coolify bootstrap and application revision operator build.
- [x] Add offline-from-primary R2 restore workflow and structural verification utility.
- [x] Add portable Neon daily sync service, endpoint pinning, promotion block and heartbeat.
- [x] Document planned migration, outage restore, fencing and application/Coolify recovery procedure.
- [x] Foundation CI and independent review (PR #1).
- [ ] Completion PR CI and independent review.
- [ ] Disposable Ubuntu 24.04 host bootstrap and complete end-to-end restore drill.
- [x] Add guarded fresh database role creation and effective permission audit.
- [x] Add opt-in source-pinned alternative backup scheduler.
- [x] Implement version-matched encrypted Coolify export/restore and scheduler.
- [ ] Provision provider-specific Coolify resources and certificates on a replacement host.
- [x] Implement signed encrypted archive manifests and isolated weekly restore tooling.
- [ ] Transactionally captured backup-time sequence/row manifest (requires application operator changes).
- [ ] Rehearse production/staging deployments without real deliveries or payments.
- [x] Implement external sampled readiness and authenticated continuity gate (candidate; CI/review pending).
- [ ] Inventory live proxy and service lifecycle; implement and verify isolated API slot cutover, draining and rollback (see [deployment continuity](deployment-continuity.md)).
- [x] Implement encrypted secret-bundle recovery and replacement-host preparation.
- [ ] Activate and verify independent key custody, remote retention and weekly recovery timer.
- [ ] Measure recovery time and validate cutover/reconciliation.
- [x] Hosted Actions checks operational on foundation PR.

The live daily Neon sync is already working; this repository implementation has not been installed on production. No automatic failover or live application merge.
