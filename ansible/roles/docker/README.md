# docker

Docker CE from the upstream apt repository, a daemon-wide log cap and a scheduled
prune of unreferenced images. Holds no state of its own.

## Hosts

Runs in `site.yml` on `nodes` (`rpi_nodes`, `app_nodes`, `dmz_nodes`, `rybbit_nodes`),
`media_acq_nodes`, `jellyfin_nodes` and `atlantis_nodes`, tag `docker`. Not on the
k3s nodes, which use containerd directly.

```sh
cd ansible && ansible-playbook site.yml --limit <group> --tags docker --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit <group> --tags docker
```

## What it installs

- Apt repository `download.docker.com` with the key pinned by checksum in
  `/etc/apt/keyrings/docker.asc`; packages `docker-ce`, `docker-ce-cli`,
  `containerd.io`, `docker-buildx-plugin`, `docker-compose-plugin`.
- `ansible_user` added to the `docker` group.
- `/etc/docker/daemon.json`: `json-file` log driver, `max-size 10m`, `max-file 3`.
  A change restarts the Docker daemon.
- `/usr/local/sbin/docker-image-prune` with `docker-image-prune.service` and
  `docker-image-prune.timer`. The script removes every image that no container,
  running or stopped, references, except the references listed in
  `<docker_image_prune_keep_dir>/*.list`, then drops BuildKit cache older than
  `docker_build_cache_max_age`.

## Variables

| Variable                         | Default              | Notes                                                            |
| -------------------------------- | -------------------- | ---------------------------------------------------------------- |
| `docker_image_prune_enabled`     | `true`               | Starts/enables or stops/disables the timer                       |
| `docker_image_prune_on_calendar` | `Sun *-*-* 04:30:00` | Daily on `rpi_nodes` (`group_vars/rpi_nodes.yml`)                |
| `docker_build_cache_max_age`     | `168h`               | BuildKit cache filter                                            |
| `docker_image_prune_keep_dir`    | (group_vars)         | `/etc/docker-image-prune/keep.d`, in `group_vars/all/common.yml` |

## Keep lists

An image that must stay on disk without a container goes into a `*.list` file in
the keep directory, one reference per line, written by the role that needs it
(for example `rpi_ha_standby`, `thread_matter`, `atlantis`). A manual
`docker image prune -a` ignores the lists and deletes those images.

## Verify

```sh
docker info --format '{{.LoggingDriver}}'
systemctl list-timers docker-image-prune.timer
sudo systemctl start docker-image-prune && journalctl -u docker-image-prune -n 20
```

On the DNS pair Docker packages are excluded from unattended upgrades
(`common_uu_package_blacklist`, see the `common` role), so Docker updates there
come from a run of this role.
