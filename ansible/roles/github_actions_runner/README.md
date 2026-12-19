# github_actions_runner

Self-hosted GitHub Actions runner on `ct-srv-atlantis-01` (`atlantis_nodes`) for the
Terraform plan/apply/drift workflows (ADR-021) and the declared-vs-live drift guard
`.github/workflows/drift-check.yml` (ADR-027). The runner polls GitHub outbound; no
inbound webhook or public endpoint is needed.

## What it sets up

Always (no token needed):

- System user `actions-runner` (no login shell, in group `docker`), home and install
  directory `/opt/actions-runner`.
- The runner release `github_actions_runner_version`, downloaded, extracted and its
  `bin/installdependencies.sh` run, only if `/opt/actions-runner/run.sh` does not exist.
- For `drift-check.yml`: `k3s-server-ca.crt` and `drift-check-kubeconfig.yaml`
  (read-only `drift-checker` ServiceAccount token, `0600`) and
  `drift-check-ntfy-topic.txt` (`0600`) in `/opt/actions-runner`, `python3-yaml`, and
  `kubectl` at `github_actions_runner_kubectl_version` in `/usr/local/bin`.

Only when `github_actions_runner_registration_token` is set:

- `config.sh --unattended --replace` with name `ct-srv-atlantis-01` and labels
  `self-hosted,linux,x64,homelab`, skipped if `/opt/actions-runner/.runner` exists.
- `svc.sh install actions-runner` (unit
  `actions.runner.<owner>-<repo>.<runner name>.service`) if the unit is missing, then
  `svc.sh start`.

## Key variables

| Variable                                   | Default                         |
| ------------------------------------------ | ------------------------------- |
| `github_actions_runner_version`            | `2.336.0`                       |
| `github_actions_runner_dir`                | `/opt/actions-runner`           |
| `github_actions_runner_user`               | `actions-runner`                |
| `github_actions_runner_name`               | `ct-srv-atlantis-01`            |
| `github_actions_runner_labels`             | `self-hosted,linux,x64,homelab` |
| `github_actions_runner_registration_token` | `""`                            |
| `github_actions_runner_kubectl_version`    | `v1.31.4`                       |

## Deploy

Runs last in the `atlantis_nodes` play of `site.yml`, after `atlantis`. Without a
token the role only stages the software and the drift-check files:

```sh
cd ansible && ansible-playbook site.yml --limit atlantis_nodes --tags github_actions_runner --check
cd ansible && ansible-playbook site.yml --limit atlantis_nodes --tags github_actions_runner
```

To register (new LXC, or after the runner was removed on GitHub), create a
registration token in the repository settings (Actions, Runners, New self-hosted
runner). It is short-lived and single-use; pass it only on the command line, never
commit it:

```sh
cd ansible && ansible-playbook site.yml --limit atlantis_nodes --tags github_actions_runner \
  --extra-vars github_actions_runner_registration_token=<token>
```

To re-register an existing install, delete `/opt/actions-runner/.runner` first; the
registration task is skipped while it exists.

## Verify

```sh
systemctl status 'actions.runner.*'
```

The runner shows as Idle under the repository's Actions runners. `gh run list` shows
the next scheduled `drift-check.yml` run succeeding.

## Dependencies

- Vault: `vault_drift_checker_token`, `vault_ntfy_topic`.
- `docker` role (the user joins group `docker`), and
  [atlantis](../atlantis/README.md) for the `actions-runner` group, the toolbox image
  and `/opt/atlantis/terraform-runner.env`.
