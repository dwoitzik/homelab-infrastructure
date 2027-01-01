#!/bin/sh
# NPM admin UI (81) and plain HTTP (80) only from internal addresses.
set -eu

rule() {
  # Delete first, so a second run neither duplicates nor reorders the rules.
  iptables -w -D DOCKER-USER "$@" 2>/dev/null || true
  iptables -w -I DOCKER-USER "$@"
}

# Inserted at the top, so the ACCEPT added last ends up before the DROP.
rule -p tcp -m multiport --dports 80,81 -j DROP
rule -p tcp -s 10.0.0.0/8 -m multiport --dports 80,81 -j ACCEPT
