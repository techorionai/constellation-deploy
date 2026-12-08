# Docker Compose base

`compose.yaml` runs the base of the platform on one host: PostgreSQL, Valkey, and the Grafana LGTM stack (OpenTelemetry Collector, Prometheus, Loki, Tempo, and Grafana). Each part is a separate container. It also runs the platform services identity, events, audit, helpdesk, email, and pager. The profile `mailpit` adds an SMTP test server. Grafana sends its alerts to the pager.

The Compose docs have one page for each topic. Each page has a contents list at the top.

## Pages

- [Install the platform](install.md): This page is the one install procedure, with a check and a troubleshooting table.
- [Dev environment](dev.md): This page tells how to start a dev environment with one command, with Mailpit, and how to add test users and sample data.
- [How customers reach you](customers.md): This page tells how customers reach the help desk by email, with the web form, and with the API and MCP tools.
- [Configuration, ports, and networks](configuration.md): This page tells how to configure the Compose base, and gives its ports, networks, and telemetry.
- [Identity and users](identity.md): This page tells how to set up the identity service and how to add users and agents.
- [Events](events.md): This page tells how to run the events service and how to set the event stream ACL.
- [Audit](audit.md): This page tells how to run the audit service, the audit stream retention, and the audit stream ACL.
- [Helpdesk](helpdesk.md): This page tells how to run the helpdesk service.
- [Email](email.md): This page tells how to run the email service.
- [Pager](pager.md): This page tells how to run the pager service.
- [Service clients and provisioning](clients.md): This page tells how to make clients, how to provision the objects of a service, and how to add a service.
- [Operations](operations.md): This page tells how to run Valkey, how to change an admin password, and how to back up and restore the platform.
- [Upgrades](upgrades.md): This page tells how to upgrade from each release. The newest release is first.
- [Tests of the Compose files](tests.md): This page tells how to run the tests of the Compose files.

## Where each section is

The table gives the page of each section of the earlier single file `docs/compose.md`.

| Section | Page |
| ------- | ---- |
| Requirements | [install.md](install.md#requirements) |
| Install | [install.md](install.md#install) |
| Configuration | [configuration.md](configuration.md#configuration) |
| Ports | [configuration.md](configuration.md#ports) |
| Networks | [configuration.md](configuration.md#networks) |
| Telemetry | [configuration.md](configuration.md#telemetry) |
| Identity | [identity.md](identity.md#identity) |
| Add users and agents | [identity.md](identity.md#add-users-and-agents) |
| Events service | [events.md](events.md#events-service) |
| Event stream ACL | [events.md](events.md#event-stream-acl) |
| Audit service | [audit.md](audit.md#audit-service) |
| Audit stream retention | [audit.md](audit.md#audit-stream-retention) |
| Audit stream ACL | [audit.md](audit.md#audit-stream-acl) |
| Helpdesk service | [helpdesk.md](helpdesk.md#helpdesk-service) |
| Email service | [email.md](email.md#email-service) |
| Pager service | [pager.md](pager.md#pager-service) |
| Service clients | [clients.md](clients.md#service-clients) |
| Public clients | [clients.md](clients.md#public-clients) |
| Provisioning | [clients.md](clients.md#provisioning) |
| Add a service | [clients.md](clients.md#add-a-service) |
| Valkey | [operations.md](operations.md#valkey) |
| Change an admin password | [operations.md](operations.md#change-an-admin-password) |
| Backup and restore | [operations.md](operations.md#backup-and-restore) |
| Upgrade | [upgrades.md](upgrades.md#upgrade) |
| Upgrade from v0.21.x to v0.22.0 | [upgrades.md](upgrades.md#upgrade-from-v021x-to-v0220) |
| Upgrade from v0.20.x to v0.21.0 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0210) |
| Upgrade from v0.20.x to v0.20.6 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0206) |
| Upgrade from v0.20.x to v0.20.5 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0205) |
| Upgrade from v0.20.x to v0.20.4 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0204) |
| Upgrade from v0.20.x to v0.20.3 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0203) |
| Upgrade from v0.20.x to v0.20.2 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0202) |
| Upgrade from v0.20.x to v0.20.1 | [upgrades.md](upgrades.md#upgrade-from-v020x-to-v0201) |
| Upgrade from v0.19.x to v0.20.0 | [upgrades.md](upgrades.md#upgrade-from-v019x-to-v0200) |
| Upgrade from v0.18.x to v0.19.0 | [upgrades.md](upgrades.md#upgrade-from-v018x-to-v0190) |
| Upgrade from v0.17.x to v0.18.0 | [upgrades.md](upgrades.md#upgrade-from-v017x-to-v0180) |
| Upgrade to the helpdesk UI | [upgrades.md](upgrades.md#upgrade-to-the-helpdesk-ui) |
| Upgrade from v0.15.x to v0.16.0 | [upgrades.md](upgrades.md#upgrade-from-v015x-to-v0160) |
| Upgrade from v0.14.x to v0.15.0 | [upgrades.md](upgrades.md#upgrade-from-v014x-to-v0150) |
| Upgrade from v0.13.1 to v0.14.0 | [upgrades.md](upgrades.md#upgrade-from-v0131-to-v0140) |
| Upgrade from v0.13.0 to v0.13.1 | [upgrades.md](upgrades.md#upgrade-from-v0130-to-v0131) |
| Upgrade from v0.12.0 to v0.13.0 | [upgrades.md](upgrades.md#upgrade-from-v0120-to-v0130) |
| Upgrade from v0.11.0 to v0.12.0 | [upgrades.md](upgrades.md#upgrade-from-v0110-to-v0120) |
| Upgrade from v0.10.0 to v0.11.0 | [upgrades.md](upgrades.md#upgrade-from-v0100-to-v0110) |
| Upgrade from v0.9.0 to v0.10.0 | [upgrades.md](upgrades.md#upgrade-from-v090-to-v0100) |
| Upgrade from v0.8.0 to v0.9.0 | [upgrades.md](upgrades.md#upgrade-from-v080-to-v090) |
| Upgrade from v0.7.0 to v0.8.0 | [upgrades.md](upgrades.md#upgrade-from-v070-to-v080) |
| Upgrade from v0.6.0 to v0.7.0 | [upgrades.md](upgrades.md#upgrade-from-v060-to-v070) |
| Upgrade from v0.5.0 to v0.6.0 | [upgrades.md](upgrades.md#upgrade-from-v050-to-v060) |
| Upgrade from v0.4.x to v0.5.0 | [upgrades.md](upgrades.md#upgrade-from-v04x-to-v050) |
| Upgrade from v0.3.0 to v0.4.0 | [upgrades.md](upgrades.md#upgrade-from-v030-to-v040) |
| Upgrade from v0.2.0 to v0.3.0 | [upgrades.md](upgrades.md#upgrade-from-v020-to-v030) |
| Tests | [tests.md](tests.md#tests) |
