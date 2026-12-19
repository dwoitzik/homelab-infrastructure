# unbound

Recursive, DNSSEC-validating resolver behind AdGuard Home on both Pis
([ADR-001](../../../docs/decisions/ADR-001-unbound-recursive-dns.md)). It resolves from
the root servers itself, no forwarder. Runs on `rpi_nodes`.

## What it sets up

Docker Compose project in `/opt/unbound`:

- `unbound` (`klutchell/unbound`, digest-pinned), published on host port `5335`
  (UDP and TCP), `mem_limit: 512m`, Docker healthcheck with `dig`.
- `autoheal`, which restarts containers labelled `autoheal=true` when their
  healthcheck fails (on the Pis this also covers other labelled containers).

Files:

- `/opt/unbound/conf/unbound.conf` from `templates/unbound.conf.j2`: 4 threads, message
  and rrset caches, prefetch, serve-expired, aggressive NSEC, access only from RFC1918
  ranges and loopback, IPv4 only.
- `/opt/unbound/conf/root.hints` from `files/root.hints`.
- Local zones: `home.lan.` answers NXDOMAIN locally; `fritz.box` is a stub zone to the
  FritzBox and marked `domain-insecure`; the PTB NTP names are served as local data.
- `/etc/sysctl.d/99-unbound-buffers.conf`: `net.core.rmem_max` and `wmem_max` at 4 MiB
  for the 4 MiB socket buffers in the config.

A change to the config, root hints or compose file restarts the project.

## Deploy

```sh
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags unbound --check --diff
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags unbound
```

Run it one Pi at a time (`--limit rpi-srv-01`, then `rpi-srv-02`) when the change
restarts Unbound, so the keepalived DNS check moves the VIP instead of both resolvers
going down together.

## Verify

```sh
dig @127.0.0.1 -p 5335 . NS +dnssec     # status: NOERROR, "ad" flag set
docker ps --filter name=unbound          # healthy
```

## Dependencies

- `docker` role.
- AdGuard Home (`adguard` role) uses `127.0.0.1:5335` as its only upstream, and the
  `keepalived` health check probes port 5335 directly.
- `files/root.hints` is a static copy of the InterNIC file; refresh it when the root
  server list changes.
