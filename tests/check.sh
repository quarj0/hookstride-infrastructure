#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
while IFS= read -r -d '' script; do bash -n "$script"; done < <(find bootstrap recovery neon postgres backup coolify secrets tests -name '*.sh' -print0)
python3 -m py_compile neon/patch_operator.py neon/heartbeat.py recovery/verify.py backup/check-source.py
python3 tests/test_patch.py
python3 -m py_compile recovery/manifest.py recovery/storage.py
python3 tests/test_manifest.py
python3 tests/test_backup_output.py
python3 tests/test_erasure_gate.py
python3 tests/test_continuity_probe.py
python3 tests/test_cutover_recovery.py
grep -Fxq 'hostnossl all all all reject' postgres/pg_hba.conf
grep -Fxq 'hostnossl replication all all reject' postgres/pg_hba.conf
grep -Fxq 'fsync = on' postgres/postgresql.conf
grep -Fxq 'synchronous_commit = on' postgres/postgresql.conf
grep -Fxq 'full_page_writes = on' postgres/postgresql.conf
grep -Fq 'HOOKSTRIDE_SOURCE_DATABASE_URL:' coolify/backup.compose.yml
if grep -Eq 'HOOKSTRIDE_NEON_SYNC_URL|HOOKSTRIDE_BACKUP_AGE_IDENTITY_FILE|WEBHOOK_SIGNING_KEYS|docker.sock' coolify/backup.compose.yml; then
  echo 'Backup resource contains forbidden fields' >&2; exit 1
fi
grep -Fq 'inventory=$(docker ps -aq) ||' bootstrap/install-coolify.sh
grep -Fq 'image: ${HOOKSTRIDE_OPERATOR_IMAGE:?' coolify/backup.compose.yml
grep -Fq 'HOOKSTRIDE_OPERATOR_IMAGE: hookstride-ops:' .github/workflows/check.yml
echo 'Static infrastructure checks passed.'
