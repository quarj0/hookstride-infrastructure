# Deployment and recovery runbook

## Before loss of a server

Keep a secure off-host copy of the age private identity, full signing keyring and active key ID, Django SECRET_KEY, other application encryption secrets, R2 recovery access, DNS/Cloudflare access, and Coolify configuration recovery material. Test access without relying on the primary server. Never commit private material.

The database backup is a logical public-schema archive, not a complete PostgreSQL cluster or Coolify backup. Roles, grants, server configuration, certificates and other services must be recreated separately. Confirm the archive scope when the application schema changes.

## Planned migration

1. Prepare a new Ubuntu 24.04 host using the example inventory. Run `ansible-playbook -i <private-inventory> ansible/prepare.yml --check`, then repeat with `-e hookstride_allow_host_changes=true` only on the replacement host. Use the guarded Coolify installer workflow in [replacement-server procedure](portable-recovery.md).
2. Recreate private networks, PostgreSQL 18, TLS, application and backup roles. Review the PostgreSQL baseline and authentication rules. Do not expose PostgreSQL publicly. Apply roles/grants after restoring as the application owner; verify ownership and effective permissions.
3. Restore a verified archive to an empty isolated database using the application operator, never an occupied target. Rehearsal requires a running backup resource with access to the original primary and an empty dedicated recovery database named hookstride_recovery. The recovery TLS CA must be available to the operator. The private age identity mount must be readable by UID 10001 and is mounted only for restore.
4. Rehearse using `bash recovery/rehearse.sh ARCHIVE SHA256 RECOVERY_HOST PRIMARY_HOST` from a private root terminal. This is a rehearsal, not a production cutover. Compare schema and counts to a snapshot manifest if available; verify constraints, indexes, sequences and all encrypted signing secrets using an independently recovered keyring. Record evidence without exposing secrets. Clean up the test database and downloaded rehearsal directory after acceptance.
5. For planned cutover, pause new writes and drain deliveries; take a final verified backup and restore it into the empty replacement primary. Validate exact data and sequence equality while the old primary is quiescent. Recreate application secrets, deploy the approved production revision, test health/readiness, queues, billing and delivery behavior without external side effects. Apply the [account erasure recovery gate](account-erasure.md) before starting application services if erasure has ever been enabled. Switch traffic only after explicit approval. Keep the old primary fenced from writes.
6. Restore or re-create scheduled tasks, alerts, DNS, certificates and runner configuration. Confirm a new backup from the replacement primary before retiring the old host.

## Unexpected loss

Provision a replacement without depending on the old server. Obtain the latest suitable R2 archive and independently saved keys. The rehearsal script assumes a reachable primary and is NOT the complete outage workflow; use the operator fetch/restore primitives with an isolated target and independently verified archive hash. Never restore over existing data. Apply the [account erasure recovery gate](account-erasure.md) before starting any API, worker, sync or scheduler against the restored stores if erasure has ever been enabled. Verify application behavior before routing production traffic. Document data loss relative to the last successful backup and reconcile in-flight deliveries to prevent duplicates.

## Backup resource

Set HOOKSTRIDE_OPERATOR_IMAGE to the locally built hookstride-ops:<reviewed-commit> tag and verify it matches the recorded image ID. Use the compose definition, a private read-only backup role and a direct certificate-verified URL to the production database. Schedule `python scripts/ops/database_sync.py archive-daily` once daily at midnight UTC. Do not use the legacy `daily` mode or enable a second timer. Keep seven days of verified local archives and configure R2 expiration for postgres/ only (30 days, subject to retention requirements). Configure and test independent failure notifications. No age private identity or signing keyring belongs in the scheduled backup container.

The portable Neon sync service is in neon/. See [replacement-server procedure](portable-recovery.md) for offsite restore, sync setup and promotion fencing. No automatic failover is enabled.
