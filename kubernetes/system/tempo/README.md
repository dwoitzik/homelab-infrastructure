# Tempo

Distributed tracing backend (Grafana's own tracing product). Local storage backend
(not object-storage-backed) — traces are ephemeral debugging data, not something this
homelab needs long-term retention or Velero backup for. Deployed via the `tempo` Helm
chart from grafana-community/helm-charts (grafana/helm-charts deprecated it at 1.24.4).
HTTP API and Grafana datasource on port 3200.

Runs Tempo 3 in monolithic mode (chart 3.x): one process, no ingester or compactor,
no Kafka. The live-store WAL and the blocks share the `storage-tempo-0` volume under
`/var/tempo`; retention (72h) is enforced by the backend worker.

## Upgrade and rollback

Tempo 3 reads the vParquet4 blocks written by 2.x and writes vParquet5. There is no
in-place downgrade to 2.x: rolling back means reverting the chart version and, if 2.x
refuses the volume, deleting `storage-tempo-0` so it starts empty. Traces are
short-lived debugging data, so that loss is acceptable.

## Dependencies

None to bootstrap. Consumed via Grafana's Explore view when tracing is wired into an
app (not universal across every service in this cluster).
