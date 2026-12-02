# Account erasure commissioning and offline recovery

Account deletion stays off in all live environments until the reviewed backend and infrastructure changes, security review, disposable staging drill and retention policy are approved. Never enable it to bypass the dashboard unavailable message.

## Commission separately for staging and production

1. Provision a dedicated PostgreSQL journal on a separately managed host from Django and Go. Use direct TLS verify-full URLs, restricted network access, distinct credentials, encryption and independent backups. Never overwrite the journal from a Django/Go snapshot. Keep journal entries for at least as long as any snapshot that could resurrect data. Use separate journal, HMAC key and credentials per environment.
2. Generate the dedicated HMAC key securely (at least 32 random bytes); retain it independently with the recovery material. Never rotate or regenerate it without a reviewed migration of historical identity digests. Approve the financial retention period before enabling deletion.
3. With public access disabled, configure the six HOOKSTRIDE_ACCOUNT_ERASURE_* variables in the isolated operator (enabled=1 only there), a trusted HTTPS frontend origin and the authoritative Go database URL. Apply current migrations. Provision the journal identity first as described in the next step, then initialize the journal with python manage.py process_account_erasure --init-journal using its provisioning role. Do not initialize a new journal during recovery.
4. As journal owner, provision an independently recorded random UUID identity once: CREATE TABLE hookstride_erasure_journal_identity (id uuid PRIMARY KEY CHECK (id IS NOT NULL)); insert the single generated UUID using a parameterized command. Both runtime and recovery must SELECT the identity (the application verifies it before every journal write or replay). Neither role may mutate it. Grant the runtime role SELECT/INSERT/UPDATE on hookstride_account_erasures and SELECT on hookstride_erasure_journal_identity; grant the recovery role SELECT on both tables, no writes. Neither role may own the database, schema or tables, inherit the provisioning role, or have CREATE privileges in the journal schema. Use the following restricted grants after the owner has initialized both tables. Set HOOKSTRIDE_ACCOUNT_ERASURE_JOURNAL_ID to the UUID in the runtime and isolated operator environments. Keep the recorded journal UUID and HMAC key separately from backup archives. Confirm the identity exists and matches before activation.
5. Rehearse a disposable account: real email link in the originating browser, wrong browser rejection, simultaneous confirmations, revoked session/API keys, worker freeze/drain/purge, billing facts retained with expiry, shared workspace isolation, Go grants settled, and journal outage/retry. Verify Celery beat schedules the task, alert on failed/pending jobs and prove worker retry. Retire deployment-managed Go source secrets separately. Confirm provider-side retention and privacy copy.
6. Rehearse restoration of pre-deletion Django AND Go snapshots against a disposable independent journal; ensure deleted records do not return, repeated application is safe, unrelated tenants survive, and journal unavailability, wrong identity, unsettled financial facts or an incorrect Go authority fail closed. Only then approve staging activation, then production separately. Do not use live customer data or a live journal in synthetic CI.

### Journal grants (run only against the dedicated environment journal)

In the direct journal owner's private `psql` session, create the two distinct login roles using SQL, not an admin-role provisioning shortcut. Set unique passwords interactively with `\password hookstride_erasure_runtime` and `\password hookstride_erasure_recovery`; never include real passwords in a command, repository or transcript. If the roles already exist, inspect their ownership and inherited grants instead of blindly recreating them.

```sql
CREATE ROLE hookstride_erasure_runtime LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
CREATE ROLE hookstride_erasure_recovery LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
```

As the journal table owner, revoke default public table access and creation in the dedicated journal schema, then apply only the required grants:

```sql
BEGIN;
REVOKE CREATE ON SCHEMA public FROM PUBLIC, hookstride_erasure_runtime, hookstride_erasure_recovery;
GRANT USAGE ON SCHEMA public TO hookstride_erasure_runtime, hookstride_erasure_recovery;
REVOKE ALL ON TABLE public.hookstride_erasure_journal_identity, public.hookstride_account_erasures
  FROM PUBLIC, hookstride_erasure_runtime, hookstride_erasure_recovery;
GRANT SELECT ON TABLE public.hookstride_erasure_journal_identity
  TO hookstride_erasure_runtime, hookstride_erasure_recovery;
GRANT SELECT, INSERT, UPDATE ON TABLE public.hookstride_account_erasures
  TO hookstride_erasure_runtime;
GRANT SELECT ON TABLE public.hookstride_account_erasures TO hookstride_erasure_recovery;
COMMIT;
```

Check effective privileges with `has_table_privilege`, `has_schema_privilege`, ownership and role memberships; direct table grants alone do not prove isolation. Test each login against its direct TLS endpoint. The runtime must read the identity and upsert journal entries but must not delete or truncate entries, write the identity, or create objects. The recovery role must read both tables but must not write either. Do not perform destructive permission probes on live journal entries. Configure the runtime DSN in staging and retain the separate recovery DSN in the private operator vault. Keep the owner credentials out of both deployments. Do not run `--init-journal` with the restricted runtime or recovery role.

Generate the dedicated journal HMAC key locally in a private environment (for example, `openssl rand -hex 32`), transfer it directly into secret storage without sharing the output, and preserve an independently encrypted recovery copy. Use a different key and roles/credentials for production.

### Financial retention approval

For a Ghana-based taxable operator, the Revenue Administration Act, 2016 (Act 915), section 27, requires at least six years from the applicable tax reference date, with longer retention in specified pending disputes, applications, refunds or investigations. The Data Protection Act, 2012 (Act 843) limits personal-data retention to necessary lawful purposes. The application currently computes financial-record expiry from payment or processed-refund time, not the statutory tax reference date, and does not implement a legal-hold exception to its automatic expiry. Do not treat 2190 days as compliant. Confirm the operator's jurisdiction, accounting period, applicable filing deadlines, audit and hold procedure with its accountant/legal adviser. A provisional eight-year (2922-day) application buffer is for disposable staging only until the production schedule and lawful hold/independent accounting archive are verified. Preserve legally required financial facts outside the automatic expiry path for as long as required; do not retain webhook payloads or unrelated personal data for accounting. Do not enable production deletion solely because a positive retention setting passes the configuration check.

### Go store authority

The application staging Go Compose files configure the data-plane database as `HOOKSTRIDE_DATA_PLANE_DATABASE_URL` and supply its password separately; the config-sync service's `DATABASE_URL` is the Django source, not the Go authority. Identify the actual running Go API, worker and PostgreSQL service by Compose labels. Confirm that the API and worker use the same database, that the database contains `hookstride_data.projects` and the escrow-authority schema, and compare any Django allocation target identifiers to the actual Go authority. Zero allocations do not prove authority. Verify network reachability from the Django erasure worker through a private, persistent, certificate-verified connection; do not use a public PostgreSQL port, an ephemeral container IP or an unrelated Django/Neon URL. The staging Go Compose's internal `sslmode=disable` endpoint is not an offline recovery gate DSN. The offline gate requires the independently pinned TLS-verified restored Go endpoint.

## Mandatory gate before promotion or backup restore release

A daily Neon copy is not continuous replication. Existing infrastructure performs manual promotion only. The gate does not fence remote writers or start anything; the operator must independently stop/revoke access for all old and target API, Go ingress/delivery, workers, scheduler, payment callbacks, sync and deploy jobs, and block customer traffic. Follow the promotion fencing instructions in portable-recovery.md. Restore and migrate both target stores while offline; obtain the current independent journal, never its old snapshot. Verify the application image is the reviewed revision containing process_account_erasure. A version that predates erasure must not be used to release a restored store after erasure has ever been enabled.

Create a private root-owned mode-0600 operator.env with exactly the fields in recovery/erasure.env.example (optional signing/encryption fields only as needed). The journal DSN uses the recovery read-only role. Supply the independently recorded journal UUID and original HMAC key. Every database URL must be direct, with sslmode=verify-full and sslrootcert=/run/hookstride-db/ca.crt. Use an independently trusted PEM CA bundle for all three database hosts, not unverified certificates from a restored archive. Supply expected host:port/database names and the recorded journal UUID independently of the env file; never point the Go target at a live database.

Run from a private root terminal:

    bash recovery/erasure-gate.sh IMAGE_ID PRIVATE_NETWORK PRIVATE_ENV CA_FILE DJANGO_HOST:PORT/DB GO_HOST:PORT/DB JOURNAL_HOST:PORT/DB JOURNAL_UUID --all-writers-fenced

Django and Go may target the same VPS application database with distinct restricted roles and separate schemas. For that topology, supply the same independently recorded host:port/database for both application targets; the journal must still be on a separate host. The command validates input, checks pinned target names, actual database names and journal server address, verifies the existing independently pinned journal identity, checks migrations, and runs the application offline command. Failure means keep every writer fenced, reconcile the problem and rerun; do not initialize a replacement journal or skip records. A local lock prevents overlapping operator invocations on this host only. The explicit fencing acknowledgement is not proof of remote fencing; verify remote access restrictions independently. The command does not prove completeness of the independently operated journal or validate that a same-named target is physically isolated from live traffic.

Record success for this exact restore, target pair and journal identity without recording credentials. If either target is restored or changed again, repeat the gate. Complete all other recovery verification and obtain explicit promotion approval before opening services. Existing weekly archive-integrity automation uses an isolated network and is not a substitute for this gate.
