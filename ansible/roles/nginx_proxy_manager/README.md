# nginx_proxy_manager

Nginx Proxy Manager (NPM) on the DMZ proxy host, optionally with a CrowdSec agent
in the same Compose project, plus SSH and Docker-port hardening for that host.

## Hosts

`dmz_proxies` (ct-dmz-proxy-01), followed by `crowdsec_bouncer` in the same play.
`common`, `docker` and `monitoring_agent` reach this host through the `nodes` play.

```sh
cd ansible && ansible-playbook site.yml --limit dmz_proxies --tags nginx_proxy_manager --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit dmz_proxies --tags nginx_proxy_manager
```

## What it deploys

- `/opt/npm/docker-compose.yml` (`templates/docker-compose.yml.j2`):
  - `npm`: image `jc21/nginx-proxy-manager` pinned by digest; data in
    `/opt/npm/data`, certificates in `/opt/npm/letsencrypt`. In bridge mode it
    publishes 80, 81 (admin UI), 443 and every entry of `npm_stream_ports`.
  - `crowdsec` (when `npm_enable_crowdsec`): `crowdsecurity/crowdsec` pinned by
    digest, LAPI published on `127.0.0.1:8080` for `crowdsec_bouncer`, config in
    `/opt/npm/crowdsec/config`, data in `/opt/npm/crowdsec/data`. It reads NPM's
    logs (`/opt/npm/data/logs`) and the host's `/var/log/auth.log`, listed in
    `acquis.yaml`.
- `PasswordAuthentication no` in `/etc/ssh/sshd_config` (restarts `ssh`).
- iptables `DOCKER-USER` rules: ports 80 and 81 accepted from `10.0.0.0/8` and
  dropped from everything else, independent of the router's port forwards.

With `npm_enable_crowdsec` it also:

- installs rsyslog with the traditional timestamp format
  (`/etc/rsyslog.d/49-crowdsec-traditional-format.conf`), so the host writes a
  flat `/var/log/auth.log` that CrowdSec's parsers read;
- adds a root cron job `crowdsec-hub-upgrade` (Sundays 04:00:
  `cscli hub upgrade`, then container restart, log
  `/var/log/crowdsec-hub-upgrade.log`);
- installs `/usr/local/bin/crowdsec-healthcheck.sh`, run from cron every 5
  minutes, which writes `crowdsec_container_up` and `crowdsec_acquis_source_missing`
  to `/opt/docker/node_exporter/textfile_collector/crowdsec_healthcheck.prom` for
  `CrowdSecContainerDown` and `CrowdSecAcquisitionSourceMissing`
  (`kubernetes/system/monitoring/silent-failure-alerts.yml`).

`templates/authelia.conf.j2` and `templates/headscale.conf.j2` are not deployed by
the role. They are the "Custom Nginx Configuration" snippets pasted into the
matching NPM proxy hosts in the UI.

## Variables

| Variable              | Default (role) | `group_vars/dmz_proxies.yml`          |
| --------------------- | -------------- | ------------------------------------- |
| `npm_network_mode`    | `bridge`       | `bridge`                              |
| `npm_enable_crowdsec` | `false`        | `true`                                |
| `npm_stream_ports`    | `[]`           | `25565:25565`, `25566:25566`          |
| `crowdsec_enroll_key` | unset          | unset (console enrollment not active) |

`group_vars/rpi_nodes.yml` also sets `npm_network_mode` and `npm_enable_crowdsec`,
but the role does not run on the Pis; the Pi play only removes a leftover
`/opt/npm` stack.

## Verify

```sh
docker compose -f /opt/npm/docker-compose.yml ps
systemctl status npm-docker-user; iptables -L DOCKER-USER -n --line-numbers
docker exec crowdsec cscli metrics       # acquisition lines for both log files
cat /opt/docker/node_exporter/textfile_collector/crowdsec_healthcheck.prom
```

## State and restore

Proxy hosts, streams (the Minecraft stream configs included), access lists and
certificates live in NPM's own database and files under `/opt/npm/data` and
`/opt/npm/letsencrypt`, configured through the NPM UI, not by Ansible. CrowdSec's
state is under `/opt/npm/crowdsec`. Restore the LXC from PBS
(`DISASTER-RECOVERY.md`), then run the role.
