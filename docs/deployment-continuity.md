# Application deployment continuity (candidate, not activated)

## Why this is needed

The application repository's current Coolify Compose definitions contain a single
routable API service per environment, dependent on migration completion.
Gunicorn workers inside one container do not provide container-level redundancy.
The dashboard previously stopped rendering if its authenticated profile read
failed. Internal readiness alone does not demonstrate that the public route
continued serving during replacement.

## Acceptance gate

From a trusted machine outside the VPS, use an isolated synthetic account and a
short-lived session token supplied through HOOKSTRIDE_PROBE_TOKEN (never a CLI
argument, repository variable, or log). Run the probe over an entire deployment,
including the baseline and post-cutover observation window:

    python3 deploy/continuity_probe.py --origin https://api-dev.hookstride.com --duration 300

For production only after staging acceptance and explicit approval, use the
production API origin and a separate synthetic account/token. A public-only
diagnostic is available but is not authenticated acceptance. The gate checks
external readiness and authenticated profile access concurrently, reports status
and elapsed time without response data, and exits nonzero if any sample fails.
It cannot prove continuous availability between samples or validate event delivery.
Ensure the probe runs long enough to cover the whole deployment; repeat under
load and with authenticated browser navigation. No secrets or live customer data
should be included in the evidence.

## Proposed rollout topology

Do not duplicate the current entire Compose project: it contains persistent
state, one-shot migrations, fixed private egress addresses and singleton jobs.
Duplicating it can conflict with networking, queues, periodic work and storage.

1. Inventory the exact live Coolify resources, proxy, networks, database, Redis,
   volumes, signing configuration and resource headroom separately for dev and
   production. Identify which stateful services actually restart on rollout.
2. Keep PostgreSQL, Redis, egress gateways and singleton scheduling/recovery
   services stable across an ordinary API release. Preserve worker isolation.
3. Stage a separate stable public proxy route and two API slots on the existing
   private application networks. Both slots use the same environment's durable
   state and compatible session/signing configuration; no new public API ports.
4. Run reviewed additive/expand migrations once under a release lock while the
   old version remains compatible. Defer destructive contract migrations until
   neither the old release nor the rollback window needs them.
5. Start the inactive slot from the reviewed immutable image; validate direct
   readiness and a synthetic authenticated read before routing any traffic.
6. Change only the stable proxy's active upstream, with a verified graceful reload
   or equivalent atomic route update. Keep the previous slot running. Use the
   public continuity gate and authenticated browser acceptance to observe cutover.
7. If candidate readiness or post-switch acceptance fails, restore the previous
   upstream before retiring anything. Abort if the previous version cannot safely
   use the current schema. Never automatically replay ambiguous writes.
8. Drain old API requests before stopping the previous slot. Roll workers
   separately with graceful completion, durable recovery and duplicate-delivery
   reconciliation. Do not run competing singleton schedulers.
9. Verify exact accepted-event reconciliation using synthetic destinations and
   idempotency keys, and test rollback with a deliberately unhealthy candidate.
   Verify zero sampled availability failures and no accepted event loss.

## Release blockers

The stacked candidate adds a loopback-only Nginx controller and real proxy stress
rehearsal. It is not the live Coolify proxy integration or automatic deployment. Live Coolify/proxy topology, credentials, deployment logs,
resource headroom, migration compatibility and worker behavior must be verified
before implementing and activating the route switch. Do not change DNS,
production domains, secrets, volumes, active containers or provider settings
from this candidate. CI and independent review are required before merge.

## Isolated proxy implementation

The candidate owns a private directory and its own Nginx process, never the
system proxy. All three ports bind or connect only to loopback. It serializes
switches, checks the previous slot, verifies the candidate readiness and
authenticated profile, atomically replaces its own configuration, checks Nginx
syntax, gracefully reloads and requires three consecutive verified proxy reads.
On a failed post-switch gate it restores the previous configuration and verifies
the old slot. Both application processes remain running. Automatic application
stop, migration execution, Docker socket access, DNS changes and Coolify API
calls are intentionally absent. A failed rollback requires manual intervention.
The controller is not a production deployment script. It durably records the
previous slot before changing its isolated configuration. An interrupted
switch blocks subsequent switches and stops until the operator runs `recover`
with the same private directory, host, ports and synthetic probe token. Recovery
conservatively restores the previous slot, verifies readiness and authenticated
proxy responses, and only then removes the pending record. If the previous slot
is unhealthy or the journal is invalid, the operator must investigate; the
journal remains intact. Both slots must be retained until recovery completes.
This does not recover a dead Nginx master or handle incompatible migrations.
Deterministic interruption tests cover invalid journals and failed recovery.
The isolated runtime suite additionally kills a real controller subprocess
with SIGKILL before reload and after verified reload, then checks the persisted
journal, blocked operations and recovery from a fresh controller instance.
These synthetic proxy tests do not replace a rehearsal on the real staging
Coolify topology.

Run `python3 tests/test_api_cutover_runtime.py` on a disposable Linux host
with Nginx installed and unprivileged ports available. The test starts only
synthetic local HTTP servers, checks at least 8,000 authenticated reads with
16 simultaneous clients, 12 graceful switches, a held request across the
first reload, and a deliberately failed post-switch gate with rollback. Every
request must return a successful response consistent with the selected slot.
No live API, credentials or delivery traffic are involved. This does not
establish real Django capacity or production availability.

Before live integration, inventory the actual Coolify proxy and backend
network route, establish stable Redis/database/egress dependencies and test
real synthetic event acceptance and exact reconciliation. No runtime or
configuration activation is authorized by this PR.

### Explicit unhealthy-slot recovery

If the active slot becomes unhealthy after acceptance, an operator may run
`switch --emergency --slot <retained-healthy-slot>` with the same directory,
ports, host and synthetic token. This bypasses only the current-slot health
precondition; the destination must pass direct readiness and authenticated
checks, and the reloaded route must pass the same post-switch checks. A failed
switch or rollback requires operator investigation. Never retire either slot
while recovery is unresolved. The isolated runtime test also observes the
candidate route before injecting a rollback failure and verifies recovery from
a deliberately unhealthy active slot, including refusal of an unhealthy target.
