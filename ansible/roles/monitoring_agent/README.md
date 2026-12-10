# monitoring_agent

Metrics and log shipping for the Docker hosts outside the cluster (`nodes` group in
`site.yml`: the Raspberry Pis, ct-srv-docker-01, ct-srv-rybbit-01 and the DMZ LXCs).

- **node_exporter** (`/opt/docker/node_exporter`), port 9100, scraped by Prometheus.
  The textfile collector directory is shared with roles that publish their own
  metrics.
- **Grafana Alloy** (`/opt/docker/alloy`) pushes logs to Loki at `loki_push_url`. DMZ
  hosts push by IP to the `traefik-loki-dmz` push-only entrypoint and verify the
  certificate by `loki_push_tls_server_name` (`group_vars/dmz_nodes.yml`).

## Log labels

The labels are the ones the former Promtail config produced, so LogQL written against
Promtail still works:

| Source                         | Labels                                        |
| ------------------------------ | --------------------------------------------- |
| `/var/log/syslog`              | `job="syslog"`, `host`, `filename`            |
| `/var/log/auth.log`            | `job="auth"`, `host`, `filename`              |
| Docker containers (Docker API) | `job="docker"`, `host`, `container`, `stream` |

`host` is the inventory hostname. Hosts without rsyslog (currently the Pis) have no
`/var/log/syslog`, so only container logs arrive from them.

## Deploy

```bash
ansible-playbook ansible/site.yml --limit <host> --tags monitoring_agent --check --diff
ansible-playbook ansible/site.yml --limit <host> --tags monitoring_agent
```

Verify in Loki that `{host="<host>"}` has fresh lines with the labels above, and
`docker logs alloy` shows no `error` lines.

## Migration from Promtail

Promtail reached end of life on 2026-03-02. When the role finds the old
`/opt/docker/promtail` deployment it runs a one-off cutover:

1. Pull the Alloy image while Promtail still runs, so the gap stays short.
2. Stop Promtail and copy its positions file to
   `/opt/docker/alloy/data/promtail-positions.yaml`. `loki.source.file` converts it on
   first start (`legacy_positions_file`), so syslog and auth.log resume where Promtail
   stopped.
3. Start Alloy with a cutover config that drops container lines older than 3 minutes.
   Docker positions cannot be converted (`loki.source.docker` keys them by the full
   discovery label set), so Alloy reads each container's retained json-file log
   (up to 30 MB with the `docker` role's rotation) from the start. Promtail already
   shipped those lines; sent again in one burst they push the stream over Loki's
   per-stream rate limit, Loki splits it into `__stream_shard__` streams, and the
   copies then show up twice because query-time deduplication only works within one
   label set.
4. Wait for Alloy to record its container positions, remove `/opt/docker/promtail`,
   and switch to the normal config.

## Restore

Stateless apart from read positions in `/opt/docker/alloy/data`. If that directory is
lost, Alloy re-reads every container's retained log once, which can duplicate the
last hour of busy containers in Loki (step 3 above).

## Dependencies

`docker` role (Docker engine, log rotation), Loki in the cluster reachable on
`loki_push_url`.
