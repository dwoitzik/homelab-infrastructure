# atlantis

Terraform toolbox and credentials for the self-hosted plan, apply and drift workflows
on `ct-srv-atlantis-01` (`atlantis_nodes`). The Atlantis server itself was replaced by
comment-triggered GitHub Actions workflows (ADR-021); the role keeps its name, and it
removes the retired server's leftovers.

## What it sets up

- Group `actions-runner` and `/opt/atlantis` (root, group `actions-runner`, `0750`).
- Removes the retired server: stops its compose project if
  `/opt/atlantis/docker-compose.yml` exists, deletes `docker-compose.yml`,
  `repos.yaml`, `data` and `.env`.
- Image `atlantis-custom:toolbox`, built from `files/Dockerfile` in
  `/opt/atlantis/build`: the pinned `hashicorp/terraform` image plus
  `files/pve-root-ca.crt` in the trust store, so `terraform/stacks/proxmox` verifies
  Proxmox's TLS. Runs as `65534:65534`. Rebuilt only when the Dockerfile or the CA
  file changes.
- `/etc/docker-image-prune/keep.d/atlantis.list`: keeps the toolbox and its base
  image through the `docker` role's weekly image prune. The workflows only
  `docker run --rm` it, so no container references it between jobs.
- `/opt/atlantis/terraform-runner.env` (root, group `actions-runner`, `0640`): the
  provider credentials the workflows pass with `docker run --env-file` (MikroTik,
  Garage S3 state backend, Proxmox API token, Cloudflare). Kept on this host so
  Ansible Vault stays the only credential store. The task runs with `diff: false`, so
  check-mode diffs never print it.

`.github/workflows/terraform-apply.yml` and `terraform-drift.yml` run
`atlantis-custom:toolbox` with that env file.

## Key variables

| Variable                        | Default                  |
| ------------------------------- | ------------------------ |
| `atlantis_base_dir`             | `/opt/atlantis`          |
| `atlantis_runner_group`         | `actions-runner`         |
| `atlantis_image_tag`            | `toolbox`                |
| `atlantis_mikrotik_user`        | `terraform`              |
| `atlantis_aws_endpoint_url_s3`  | `https://s3.woitzik.dev` |
| `atlantis_proxmox_api_token_id` | `terraform@pve!atlantis` |

The Terraform version is the tag of the `FROM` image in `files/Dockerfile`;
`scripts/check-terraform-version.sh` keeps CI's pin equal to it.

## Deploy

Runs in the `atlantis_nodes` play of `site.yml`, after `common`, `docker` and
`node_exporter_native`, before `github_actions_runner`.

```sh
cd ansible && ansible-playbook site.yml --limit atlantis_nodes --tags atlantis --check
cd ansible && ansible-playbook site.yml --limit atlantis_nodes --tags atlantis
```

## Verify

```sh
docker image ls atlantis-custom
docker run --rm --entrypoint terraform atlantis-custom:toolbox version
ls -l /opt/atlantis/terraform-runner.env   # root:actions-runner 0640
```

## Dependencies

- Vault: `vault_atlantis_mikrotik_password`, `vault_atlantis_aws_access_key_id`,
  `vault_atlantis_aws_secret_access_key`, `vault_atlantis_proxmox_api_token_secret`,
  `vault_atlantis_cloudflare_api_token`. The names are historical; these are the live
  Terraform credentials.
- `docker` role (Docker engine, `docker_image_prune_keep_dir`).
- [github_actions_runner](../github_actions_runner/README.md) runs the jobs that use
  the image and env file.

## Rebuild

Nothing on this host is stateful: Terraform state lives in Garage. A rebuilt LXC gets
everything back from this role and `github_actions_runner`.
