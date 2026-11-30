# Hookstride infrastructure

Private provider-independent deployment and disaster recovery tooling. Production remains Django/Celery on PostgreSQL 18; staging upgrades are independent.

Read [replacement-server procedure](docs/portable-recovery.md), [recovery runbook](docs/recovery.md) and [acceptance checklist](docs/roadmap.md).

The repository includes opt-in Ubuntu preparation, reviewed-installer bootstrap, the verified PostgreSQL baseline, guarded role initialization and audit, backup Compose and optional systemd backup scheduler, operator build from an exact application commit, offsite R2 restore independent of the original VPS, read-only verification and Neon synchronization service. No production deployment is triggered by CI.

Run `bash tests/check.sh` locally. The GitHub check also validates Compose. Clean-host runtime acceptance, Coolify control-plane restore automation, signed manifests and weekly recovery automation remain open. Do not install over a working host. Keep all real credentials, inventories, private keys, backups and actual provider settings outside Git.

No automatic failover: the daily Neon snapshot is not continuous replication. Promotion requires explicit fencing and reconciliation.
