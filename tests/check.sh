#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n recovery/rehearse.sh
bash -n tests/check.sh
grep -Fxq 'hostnossl all all all reject' postgres/pg_hba.conf
grep -Fxq 'hostnossl replication all all reject' postgres/pg_hba.conf
grep -Fxq 'fsync = on' postgres/postgresql.conf
grep -Fxq 'synchronous_commit = on' postgres/postgresql.conf
grep -Fxq 'full_page_writes = on' postgres/postgresql.conf
grep -Fq 'HOOKSTRIDE_SOURCE_DATABASE_URL:' coolify/backup.compose.yml
! grep -Eq 'HOOKSTRIDE_NEON_SYNC_URL|HOOKSTRIDE_BACKUP_AGE_IDENTITY_FILE|WEBHOOK_SIGNING_KEYS|docker.sock' coolify/backup.compose.yml
echo 'Static infrastructure checks passed.'
