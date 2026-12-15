# Renovate

Dependency-update bot, runs as a CronJob (every 2 hours) against this repo.

## Storage

None — clones the repo fresh into a `/tmp` emptyDir on every run.

## Policy — encoded in `renovate.json` at the repo root, not just described here

- **Auto-merge** (after a 3-day release-age soak): patch/minor/digest updates on
  stateless Kubernetes manifests, GitHub Actions, pre-commit hooks, and Terraform
  providers.
- **Manual PR only, always**: any major version bump, and *any* update (patch, minor,
  or major) touching a named stateful/critical service — Vault, Authelia, Garage,
  Vaultwarden, Postgres, Redis/Valkey, Nextcloud, Paperless, Gitea, Immich, Velero's
  restic/kopia plugin, paperless-gpt. See `renovate.json`'s own `packageRules` for the
  exact list and the reasoning behind each rule (several trace back to real prior
  incidents — a major Terraform provider bump OOM'd this same CronJob once, for
  instance).

## Known gotchas

- **Don't start a manual run while a scheduled one is running.** `concurrencyPolicy:
  Forbid` only guards the CronJob's own Jobs; `kubectl create job --from=cronjob/renovate`
  bypasses it. Two runs at once (one at ~2.9 GiB after a 57-branch backlog) pushed
  vm-srv-k3s-11 into page-fault thrashing (load 220) and the API server timed out for
  about 20 minutes. Check `kubectl -n apps get pods | grep renovate` first. The memory
  request is 2Gi so the scheduler accounts for a normal run, and the control-plane
  node has kubelet eviction thresholds (`k3s_node_tuning`) so a burst evicts the pod
  instead of stalling the node.
- **Manual-merge PRs block everything else.** Renovate stops opening PRs once
  `prConcurrentLimit` open PRs exist, and the dashboard lists the rest under
  "Rate-Limited". With the preset's limit of 10, ten PR-only updates (k3s minors,
  Ansible-applied images, Dockerfile bases) froze about 55 updates for over a week,
  auto-mergeable ones included. The limit is now 30, Dockerfile base images
  auto-merge, and `.github/workflows/renovate-stale-prs.yml` pings ntfy every Monday
  while a Renovate PR is older than seven days.
- **Memory limit is set generously above the actual heap cap** (V8's own heap plus git
  clone/worktree overhead runs 20-50% over the `--max-old-space-size` figure) — this
  was tuned after two real OOMKilled incidents from repo growth and a major Terraform
  provider bump respectively. Don't set the container memory limit close to the heap
  cap if you resize this.
- **Authenticates as a GitHub App** (`homelab-renovate-dwoitzik`, installed on this
  repository only; permissions: contents, pull requests, issues, workflows, statuses
  write; checks, metadata read). The `app-token` init container signs a JWT with the
  app's private key and exchanges it for a one-hour installation token, so no
  long-lived token exists. Vault `secret/renovate` holds `app-id`, `installation-id`
  and `private-key` (PEM). PRs and comments come from the app's bot account, which
  keeps them out of the owner's participation notifications. If runs stop, read the
  `app-token` container log first: a 401 there means the key or app ID is wrong, a
  404 means the installation ID is.
- **No merges during the Velero backups needs two settings.** `schedule`
  (`* 0-1,6-23 * * *`, UTC) only stops new branches. For a branch that already has a PR,
  Renovate keeps updating and auto-merging outside the schedule unless
  `updateNotScheduled` is `false`. With `schedule` alone, #1616 merged at 05:05 UTC on
  2026-12-15, the rollout replaced a pod during `daily-backup` (05:00 UTC), and the
  backup ended PartiallyFailed. The CronJob has no `timeZone`, so its runs start at odd
  UTC hours in winter and even ones in summer; the schedule covers both.
- **A run must finish within an hour.** The App installation token expires after
  one hour and is minted once per run, so anything still running after that fails
  with `401 unauthorized` and the Job errors. Release notes for Renovate's own image
  (hundreds per major) kept runs CPU-bound past that mark at a 500m CPU limit;
  `fetchChangeLogs` is off for that package and the limit is one core. A normal run
  takes 10 to 20 minutes; check the Job durations if 401s show up again.
- **`RENOVATE_GIT_AUTHOR` is the App's bot identity**
  (`homelab-renovate-dwoitzik[bot] <357019668+...@users.noreply.github.com>`). Renovate
  commits through the API, so GitHub records the bot as author; Renovate compares that
  with `gitAuthor` to decide whether a human edited the branch. With the old personal
  address every Renovate PR showed up under "PR Edited (Blocked)" on the dashboard and
  was never rebased or auto-merged.
