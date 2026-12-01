# Hookstride infrastructure

Private provider-independent deployment and disaster recovery tooling. Production remains Django/Celery on PostgreSQL 18; staging upgrades are independent.

Read [recovery automation activation](docs/recovery-automation.md), [replacement-server procedure](docs/portable-recovery.md), [recovery runbook](docs/recovery.md) and [acceptance checklist](docs/roadmap.md).

The repository includes opt-in Ubuntu preparation, reviewed-installer bootstrap, the verified PostgreSQL baseline, guarded role initialization and audit, backup Compose and optional systemd backup scheduler, operator build from an exact application commit, offsite R2 restore independent of the original VPS, read-only verification and Neon synchronization service. No production deployment is triggered by CI.

Run `bash tests/check.sh` locally. The GitHub check also validates Compose. Signed archives, isolated weekly recovery, encrypted secret bundles and Coolify control-plane backup/restore tooling are included. Clean-host runtime acceptance and operator activation remain open. Do not install over a working host. Keep all real credentials, inventories, private keys, backups and actual provider settings outside Git.

No automatic failover: the daily Neon snapshot is not continuous replication. Promotion requires explicit fencing and reconciliation.

Before commissioning self-service deletion, follow [account erasure recovery gate](docs/account-erasure.md). No restored or promoted store may serve customer traffic until the independent journal has been reapplied offline.
