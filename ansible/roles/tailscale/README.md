# tailscale

Installs Tailscale on the Pis and joins them to the Headscale tailnet. A Pi advertises
subnet routes or an exit node only when its inventory line opts in. Runs on
`rpi_nodes` from its own playbook, not from `site.yml`.

## What it sets up

- Tailscale apt repository (signing key pinned by checksum) and the `tailscale` package;
  `tailscaled` enabled and started.
- IPv4 and IPv6 forwarding in `/etc/sysctl.d/99-tailscale-forwarding.conf`.
- `tailscale up` against `tailscale_login_server` with the auth key, only when the node
  is not already running in a tailnet. On a connected node, `tailscale set` re-applies
  the advertised routes and exit-node flag.
- Removes any leftover iptables DNAT for Traefik's VIP on port 443 and saves the rules
  to `/etc/iptables/rules.v4` and `rules.v6` (`iptables-persistent`).

## Variables

| Variable                        | Default                         | Purpose                                                |
| ------------------------------- | ------------------------------- | ------------------------------------------------------ |
| `tailscale_login_server`        | `https://headscale.woitzik.dev` | Headscale control server.                              |
| `tailscale_advertise_routes`    | `""`                            | Subnets to advertise; set per host in `inventory.ini`. |
| `tailscale_advertise_exit_node` | `false`                         | Offer the node as exit node; set per host.             |
| `tailscale_accept_dns`          | `false`                         | Accept DNS settings from the tailnet.                  |
| `tailscale_traefik_metallb_vip` | `10.0.20.200`                   | Only used to find the old DNAT rule to remove.         |

In `inventory.ini`, `rpi-srv-02` advertises `10.0.20.0/24` and the exit node;
`rpi-srv-01` advertises nothing. Advertised routes still need approval in Headscale.

## Deploy

```sh
cd ansible && ansible-playbook tailscale.yml --check --diff
cd ansible && ansible-playbook tailscale.yml
```

## Verify

```sh
tailscale status
```

## Dependencies

- `tailscale_authkey`, mapped from `vault_tailscale_authkey` (Ansible Vault) in
  `group_vars/all/common.yml`. Only needed for the first join.
- A reachable Headscale (`kubernetes/apps/headscale`).
