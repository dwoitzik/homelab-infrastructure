# haproxy

TCP pass-through on the edge VIP `10.0.20.5` (ports 80 and 443) to Traefik's MetalLB
address `10.0.20.200`, so clients that use the VIP reach the cluster ingress through
whichever Pi holds it. Runs on `rpi_nodes`.

## What it sets up

- `haproxy` from apt, enabled and started.
- `net.ipv4.ip_nonlocal_bind=1`, persisted in
  `/etc/sysctl.d/99-haproxy-nonlocal-bind.conf`, so HAProxy can bind the VIP on the
  Pi that does not hold it.
- `/etc/haproxy/haproxy.cfg`: frontend `k3s_gateway` in `mode tcp`, backend
  `k3s_traefik` with a health check on port 80. TLS is not terminated here.

A config change restarts HAProxy.

## Deploy

```sh
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags haproxy --check --diff
cd ansible && ansible-playbook site.yml --limit rpi_nodes --tags haproxy
```

## Verify

```sh
systemctl status haproxy
ss -ltnp | grep haproxy        # listening on 10.0.20.5:80 and :443
```

## Dependencies

- `keepalived` role, which moves the VIP.
- Traefik's LoadBalancer address in the cluster.
