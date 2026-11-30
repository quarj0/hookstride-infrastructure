# Acceptance checklist

- [x] Record verified production PostgreSQL configuration and network TLS baseline.
- [x] Record existing operator integration and daily archive command.
- [ ] Review and run static checks for this repository.
- [ ] Rehearse host preparation on a disposable Ubuntu 24.04 VPS.
- [ ] Automate version-pinned Docker/Coolify installation and restore of Coolify configuration.
- [ ] Automate database provisioning, certificate setup, role creation and privilege verification on a fresh host.
- [ ] Implement reviewed, separately triggered full outage restore and signed backup manifest verification.
- [ ] Implement and test production/staging Compose and secrets restoration from approved application revisions.
- [ ] Implement Neon recovery synchronization with explicit target identity and safe refresh semantics.
- [ ] Verify remote retention and independent key custody.
- [ ] Automate weekly isolated restore checks and alerting.
- [ ] Perform a clean-server recovery drill and measure recovery time and data loss.
- [ ] Document and test planned traffic switch, rollback, fencing and delivery reconciliation.

No live production deployment or application branch merge is authorized by this repository foundation.
