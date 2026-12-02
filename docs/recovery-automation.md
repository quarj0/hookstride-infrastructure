# Recovery automation activation

All workflows are opt-in; do not install onto the current production server just because the PR is merged. Use a root-owned checkout at /opt/hookstride-infrastructure pinned to a reviewed commit. Install age, openssl, rclone, Docker and Python 3.12+ as applicable. Never run GitHub CI with real recovery keys.

## Signed archives

On the backup host generate an Ed25519 key with openssl genpkey -algorithm ED25519 and derive its public key with openssl pkey -pubout. Keep the private key root-only mode 0600 and store the public key independently on the recovery host. The online signing key authenticates the backup record, not a guarantee against compromise of the entire backup host. Key rotation must retain historical trusted public keys.

For the portable systemd backup scheduler configure /root/.config/hookstride/backup/manifest-private.pem, application-revision (exact 40-character deployed commit), storage.env (only the six storage credentials/settings), and heartbeat.url. The existing operator.env still controls database and archive configuration. The signed path suppresses the upstream heartbeat and publishes it only after the manifest upload is verified. The original Coolify scheduler is not modified by this PR; use one scheduler only. Migration to the portable signed scheduler requires explicit approval and a successful manual run. The signed JSON covers the verified encrypted archive name, SHA-256, byte count, completion time, and application revision, not a transactionally captured row manifest.

Manifests live under manifests/ beside postgres/; configure retention for both prefixes to match. For emergency recovery download the chosen manifest from R2, verify with the independent public key and invoke recovery/restore-signed.sh IMAGE_ID STORAGE_ENV AGE_IDENTITY MANIFEST PUBLIC_KEY HOST DB. Historical restores have no freshness restriction; decide acceptable data loss before promotion.

## Weekly recovery

Use a dedicated offsite recovery host with no Coolify installation or other containers. Run bootstrap/install-recovery-timers.sh weekly --prepare-only. Populate /root/.config/hookstride/weekly with DEDICATED_RECOVERY_HOST (explicit opt-in marker), image-id (reviewed operator image ID), postgres-image (locally available postgres@sha256 digest for PostgreSQL 18), application-revision (matching archive revision), manifest-public.pem (independently pinned), backup.agekey, storage.env (read-only R2 credentials), signing.env (only WEBHOOK_SIGNING_KEYS and WEBHOOK_SIGNING_ACTIVE_KEY_ID), heartbeat.url. Files containing credentials must be root-owned mode 0600. Maintain enough RAM for the disposable database and restore tmpfs; increase configured sizes deliberately for larger archives. The restore has no external network, no worker, no payments, no email and no production database connection. The fetch phase uses only storage credentials. A signed manifest older than 48h fails; revision mismatch fails until the reviewed recovery image is updated. Test systemctl start hookstride-weekly-recovery.service, check journal, then enable its timer. Sunday 03:00 UTC. A failure prevents heartbeat. Retain independent offline copies of the decryption and signing keyring even if the recovery host holds a copy.

## Coolify control plane

The official backup/restore instructions are at https://coolify.io/docs/core/backup-and-recovery/instance-backup and https://coolify.io/docs/core/backup-and-recovery/instance-restore. The encrypted export includes the control-plane dump, exact image identities, APP_KEY and SSH keys. It does not back up application volumes. Prepare via bootstrap/install-recovery-timers.sh coolify --prepare-only. Configure /root/.config/hookstride/coolify-backup/recipient (separate public age recipient), bucket, rclone.conf (root-only, remote named control with restricted R2 credentials), and heartbeat.url. Manually test service and enable timer at 02:00 UTC. The native Coolify backup remains independent. Keep the age identity offline.

Restore only on a fresh marked replacement host using the exact original image IDs for Coolify and its DB. Verify backup provenance and download checksum via independent records. Run coolify/restore-instance.sh ARCHIVE AGE_IDENTITY --replace-new-instance. It replaces the control-plane DB transactionally, changes only APP_KEY in the fresh installation, stages SSH keys, and leaves control plane stopped. Before starting Coolify, review restored remote-server targets, disable or fence all old writers, map the new localhost, restore needed keys with correct ownership, and review scheduled/deployment jobs. Never overwrite the new host's authorized_keys wholesale. Native installer restart and dashboard/server validation remain a manual approval boundary, not a blind auto-start.

## Infrastructure secrets

Use secrets/seal.sh PRIVATE_DIRECTORY PUBLIC_AGE_RECIPIENT OUTPUT.age to encrypt a curated directory containing recovery credentials and application/Coolify key material. Keep the encrypted bundle independently offsite; verify recovery on a trusted workstation using secrets/open.sh OUTPUT.age AGE_IDENTITY NEW_PRIVATE_DIRECTORY. Store the identity separately (never inside the bundle it decrypts), and maintain a second independently recoverable copy. No plaintext material in Git, runner artifacts, shell history or shared storage.

## Replacement host

Use Ansible prepare on the new host, then bootstrap/prepare-replacement.sh REVIEWED_INSTALLER SHA256 APP_CHECKOUT COMMIT --new-replacement-host. Restore the version-matched Coolify instance, provision the private PostgreSQL 18 resource with the recorded baseline and new TLS credentials, initialize the roles, and restore a signed archive. Do not start application services until exact revision, restored data, signing secrets, grants, worker isolation and old-primary fencing are verified. External DNS, Coolify resource identities, certificates, Redis and deployment configuration need operator confirmation because the new host differs. No automatic failover or live DNS switch. A synthetic or disposable runtime test is not proof of full replacement-host recovery.

## Validation

CI runs static checks and a synthetic PostgreSQL 18 encrypted custom-dump restore with independently generated throwaway age and Ed25519 keys, tampering tests, secret bundle round trip and sequence verification. No live account, application operator, actual Coolify instance or production data is involved. A full end-to-end recovery of the exact deployed application revision and Coolify instance must still be rehearsed on a disposable server with controlled access.

## Operator image retention and recovery

A Docker tag is not persistent storage. Coolify or Docker cleanup can remove an unused locally built operator image. The backup resource uses `pull_policy: never` and cannot download the legacy `hookstride-database-ops:verified` alias. Disable automatic deployment on the dedicated database-backup resource in Coolify; frontend-only Git pushes should not redeploy it. Check the resource's configured host, image and Compose path. Deploy the backup resource only when its own configuration or reviewed operator changes. This is an operator setting, not a change to application CI.

First restore a missing legacy image using the reviewed application bootstrap procedure, or restore a previously saved exact approved image. Do not select an arbitrary API image or use a floating registry tag. For the current legacy resource, after verifying the image provenance and PostgreSQL 18 client:

```sh
cd /opt/hookstride-infrastructure
IMAGE_ID=$(sudo docker image inspect --format '{{.Id}}' hookstride-database-ops:verified)
sudo bash bootstrap/install-operator-guard.sh "$IMAGE_ID" hookstride-database-ops:verified --prepare-only
sudo systemctl start hookstride-operator-image.service
sudo systemctl enable --now hookstride-operator-image.timer
```

For revision-tagged resources pass `hookstride-ops:REVIEWED_COMMIT_SHA` instead. The installer refuses to overwrite an existing guard. Archives are stored in root-only /var/lib/hookstride-operator-images, named by exact image ID, with a SHA-256 checksum. Keep independent encrypted copies as part of host recovery; they contain image layers (not container environment variables), so review them for embedded secrets. Check disk space before archiving; no archive is automatically deleted. The checksum detects accidental corruption, not compromise of root. The guard never replaces a tag pointing to a different ID, never pulls or builds an image, and does not run database jobs.

Before manually deploying the backup resource run `sudo systemctl start hookstride-operator-image.service`. Inspect the service journal on failure. The periodic guard detects removal within roughly a minute when Docker is healthy; it does not intercept arbitrary prune commands or eliminate a race between a check and concurrent cleanup. Exclude this operator from destructive maintenance and do not prune during backup deployment. A separate preflight is required before a Coolify deployment; the timer cannot restart a failed deployment.

For each other approved image ID used by a pinned portable backup, Neon or weekly recovery job, run `sudo bash bootstrap/operator-image.sh archive IMAGE_ID`. Updated repository runners restore missing pinned IDs from their archives before execution. Existing installed copies in /root/.config/hookstride are not silently replaced: review and install the updated runner explicitly if applicable, preserving private env, fencing markers and schedules. Do not create a second backup scheduler.

When intentionally replacing an approved image, archive the new ID first, stop the guard timer and wait for the service to finish, verify the old and new identities, update the tag and the root-only image-id/image-tag configuration together during an approved maintenance window, then start the service and enable the timer. Keep older image archives for rollback and verify the actual backup and Neon job independently. This procedure changes no PostgreSQL data or recovery keys.
