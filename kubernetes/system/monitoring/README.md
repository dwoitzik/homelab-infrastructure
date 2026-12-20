# monitoring

The observability stack: kube-prometheus-stack (Prometheus + Grafana + Alertmanager),
Loki, and everything alerting/dashboards-related that doesn't belong to a specific
workload.

## Why several dashboards/scrapers look messy right now

See the Phase 6 ADRs — Grafana's default dashboard set is
mostly kube-prometheus-stack's stock imports (some, like the AIX/macOS Node Exporter
ones, are irrelevant to this all-Linux homelab), not yet curated down to a small
useful set. Tracked as open follow-up work, not fixed as of this README.

## Storage

Prometheus's TSDB (30 days, `retentionSize` 12 GiB) and Loki's local state (WAL, TSDB
index cache, compactor; chunks are in Garage) are on the `nfs-hdd` StorageClass in
`storage-nfs-hdd.yml`: static PVs on CT220's `/archive-k8s-monitoring`, a ZFS dataset on
the archive HDD, not the boot NVMe (ADR-089). Grafana stays on `local-path`; Uptime
Kuma has its own HDD zvol (`kubernetes/apps/uptime-kuma/README.md`).

Changing either `volumeClaimTemplates` storage class is not an in-place edit: the
Prometheus operator recreates its StatefulSet by itself, Loki's needs
`kubectl delete sts loki --cascade=orphan` after the sync is rejected. Data moves need
the workload stopped (Prometheus `replicas: 0`; the Loki chart forces at least one
replica, so hold the pod Pending with a nodeSelector no node has), a copy, and the old
claim deleted so the template claim binds to the new PV.

## k3s-specific tuning (don't "correct" these back to kubeadm defaults)

`kubeControllerManager`/`kubeScheduler`/`kubeProxy` (and `kubeEtcd`, see ADR-015) are
disabled in `application.yml`. k3s runs these components inside the k3s server/agent
process. Their own metrics ports do exist (10257, 10259, 10249), but k3s binds them to
`127.0.0.1`, so the chart's ServiceMonitors, which scrape the node IP, can never reach
them and the paired critical `Kube*Down` alerts fire permanently.

They could be exposed with `kube-controller-manager-arg: bind-address=0.0.0.0` (and the
scheduler/kube-proxy equivalents) in the k3s config, but that would add nothing: all
components in the process share one metrics registry, and their series (`scheduler_*`,
controller workqueues, `kubeproxy_*`) already arrive through the `apiserver` and
`kubelet` jobs. Disabling the chart targets avoids scraping the same registry again and
opening three more ports on the nodes.

## Blackbox exporter — standalone, not the chart's subchart

`blackbox-exporter.yml` deploys `prometheus-blackbox-exporter` standalone. The
kube-prometheus-stack chart lists it as a dependency but ArgoCD doesn't render the
sub-chart from the upstream repo — so it's deployed separately here, with scrape
configs in `application.yml` (`blackbox-http`, `blackbox-authelia-health` jobs)
pointing at this standalone Service's DNS name. Probes every public hostname on the
ADR-033 allowlist, plus in-cluster health checks for Authelia and Vaultwarden (by
ClusterIP) and Jellyfin (`/health`) and Nextcloud (`status.php` with the trusted Host
header, failing on maintenance mode), whose targets Prometheus discovers from the
Service endpoints. The pod resolves through public DNS only, so in-cluster targets are
never addressed by Service name.

Minecraft has its own jobs (`minecraft-external`, `minecraft-external-dns`), not
`blackbox-*`, so it stays out of `ExternalProbeFailed` and the SLO set: a Minecraft
server-list ping through the playit relay with the playit hostname in the handshake
(module `minecraft_status_playit`; succeeds only on a real status answer with a
non-zero protocol, `probe_expect_info` carries the server version), and the public SRV
of `mc.woitzik.dev` checked through 1.1.1.1 (module `dns_mc_srv`). If the playit
hostname or port changes in `terraform/stacks/cloudflare/variables.tf`, change both
modules with it. `MinecraftExternalProbeFailed` (warning, 15 minutes) goes to Discord.

## Extra scrape targets

`scrape-targets.yml` holds PodMonitors for components whose charts ship none: Traefik
(`:9100/metrics`) and Garage (admin port `:3903/metrics`, open while
`admin.metrics_token` is unset).

## SLOs and alert routing

- `slo-rules.yml` / `slo-dashboard.yml` — 99.9% availability (blackbox `probe_success`)
  PrometheusRules and the paired Grafana error-budget dashboard. Burn-rate alerts use
  the SRE Workbook windows (ADR-085): `SLOAvailabilityFastBurn` (14.4x, 1h/5m) and
  `SLOAvailabilitySlowBurn` (6x, 6h/30m) page via the severity=critical Discord route;
  `SLOAvailabilityBudgetBurn` (1x, 3d/6h) is a severity=warning ticket that is not sent
  anywhere. These were deployed
  once but never actually evaluated for a while — a missing `release:
  kube-prometheus-stack` label meant Prometheus's `ruleSelector` never matched them
  (the same gap silently affected `hardware-temp-alerts.yml` too). Check that label is
  present on any new PrometheusRule added here, or it'll silently never fire.
- `alertmanager-config.yml` + `alertmanager-discord.yml` — routes alerts to Discord.
  The webhook URL comes from Vault via ExternalSecret; if Alertmanager ever goes
  quiet, check the webhook is still valid on Discord's side first (it has gone stale
  before — Discord returned "404 Unknown Webhook" for a rotated/deleted webhook while
  the URL in Vault still pointed at it).
- Per-domain alert rules split into their own files: `cert-manager-alerts.yml`,
  `control-plane-alerts.yml`, `hardware-temp-alerts.yml`, `postgres-alerts.yml`,
  `storage-capacity-alerts.yml`, `velero-alerts.yml`, `rybbit-alerts.yml` — one file per
  concern rather than one giant rules file.

## Loki

`loki.yml` — Loki (single binary, chunks and index in the Garage `loki-data` bucket,
30-day retention) and Grafana Alloy, the DaemonSet that ships pod logs. Alloy tails
`/var/log/pods` on each node with the same labels the retired Promtail chart produced
(`namespace`, `pod`, `container`, `app`, `job` = `namespace/app`, `instance`,
`component`, `node_name`, `stream`, `filename`), so existing LogQL, dashboards and
alerts work unchanged. Read positions live on the node (`/var/lib/alloy`), so a
restart neither re-sends nor skips lines. Alloy also reads each node's systemd
journal (`job="node/journal"`, labels `host`, `unit`, `level`, `syslog_identifier`,
`node_name`; kernel messages get `unit="kernel"`), which is what lets the k3s VMs keep
their journal in RAM only (`Storage=volatile`, `ansible/roles/k3s_node_tuning`):
after a node crash, its logs up to the last push are in Loki, not on the node.
Example: `{job="node/journal", host="vm-srv-k3s-11", unit="k3s.service"}`. Hosts outside the cluster ship with a
Docker Alloy from the Ansible `monitoring_agent` role (labels `job`, `host`,
`container`, `stream`, `filename`, unchanged from the Promtail it replaced). `loki-dashboard.yml`
provisions the Grafana dashboard as code.

Loki comes from the grafana-community `loki` chart in `Monolithic` mode (the
`grafana/helm-charts` chart of the same name is Enterprise Logs only). Its nginx
gateway is disabled: Alloy, Grafana and the DMZ push route on Traefik all talk to
`loki.monitoring.svc:3100` directly. The chart's rules sidecar is off and its RBAC is
namespaced, so Loki holds no cluster-wide Secret read.

Pipeline health alerts live in `silent-failure-alerts.yml` (groups `loki`, `alloy`), all
critical: `LokiNotReady` (kube-state-metrics, Loki itself is not scraped),
`LokiIngestionStopped` (no successful Alloy push cluster-wide while Loki is ready),
`AlloyTargetDown` (a DaemonSet pod not ready or not scraped) and `AlloyNodeLogsStopped`
(one node sends nothing while the others do). The `for:` windows (15 to 45 minutes in
total) are long enough that a Loki or Alloy restart does not page.

## Dependencies

Vault + ExternalSecrets (Discord webhook, `external-secret.yml`), CloudNativePG (for
`postgres-monitoring.yml`'s exporter sidecar pattern).
