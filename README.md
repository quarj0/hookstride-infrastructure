# Hookstride infrastructure

Private, provider-independent deployment and recovery configuration. Production remains Django/Celery on PostgreSQL 18; staging upgrades are independent.

## Current scope

This foundation records the verified database baseline, provides an opt-in Ubuntu host preparation playbook, a portable backup resource definition, and a guarded restore rehearsal. It does **not** provision a VPS, install Coolify, switch traffic, or deploy the application automatically yet. Do not apply these templates to the live server without review.

## Start here

1. Read [recovery runbook](docs/recovery.md) and [implementation checklist](docs/roadmap.md).
2. For a new Ubuntu host, copy the example inventory outside Git, install Ansible on the control machine, run the playbook in check mode, then explicitly opt in to changes.
3. Install and configure a supported Coolify release, create the private PostgreSQL 18 resource, and use the reviewed database baseline.
4. Rebuild the database operator from the reviewed application revision using its existing bootstrap script; configure the backup resource and secrets privately.
5. Download a verified R2 archive and rehearse recovery on an isolated empty database before any traffic switch.

Production data, passwords, age private identities, signing keyrings, provider tokens and real inventories must never be committed. Keep an encrypted independent recovery copy. The backup image and application are maintained in the application repository; this repository deliberately does not duplicate their recovery logic.
