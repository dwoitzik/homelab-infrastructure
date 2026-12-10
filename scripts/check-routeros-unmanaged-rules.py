#!/usr/bin/env python3
"""List RouterOS firewall rules that Terraform does not manage.

`terraform plan` only compares the objects in its state, so a rule added
on the router by hand (or by anything else) never shows up as drift. This
check reads the network stack's state, reads the live firewall tables over
the RouterOS REST API (GET only), and reports every rule whose `.id` is not
in state for that table. Dynamic rules, which RouterOS creates itself, are
skipped.

Usage:
  terraform state pull | check-routeros-unmanaged-rules.py --env-file <path>

The env file is the runner's terraform-runner.env (TF_VAR_mikrotik_url,
TF_VAR_mikrotik_user, TF_VAR_mikrotik_password).
Exit 0 if every rule is managed, 1 if any is not, 2 on a read error.
"""
import argparse
import base64
import json
import ssl
import sys
import urllib.request

# REST path -> Terraform resource type that manages rules in that table.
TABLES = {
    "ip/firewall/filter": "routeros_ip_firewall_filter",
    "ip/firewall/nat": "routeros_ip_firewall_nat",
    "ip/firewall/mangle": "routeros_ip_firewall_mangle",
    "ip/firewall/raw": "routeros_ip_firewall_raw",
    "ipv6/firewall/filter": "routeros_ipv6_firewall_filter",
    "ipv6/firewall/nat": "routeros_ipv6_firewall_nat",
    "ipv6/firewall/mangle": "routeros_ipv6_firewall_mangle",
    "ipv6/firewall/raw": "routeros_ipv6_firewall_raw",
}
SHOWN_FIELDS = ("chain", "action", "src-address", "dst-address", "in-interface",
                "protocol", "dst-port", "disabled", "comment")


def read_env(path):
    env = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                env[key] = value
    return env


def managed_ids(state):
    ids = {resource_type: set() for resource_type in TABLES.values()}
    for resource in state.get("resources", []):
        if resource.get("mode") != "managed" or resource.get("type") not in ids:
            continue
        for instance in resource.get("instances", []):
            rule_id = instance.get("attributes", {}).get("id")
            if rule_id:
                ids[resource["type"]].add(rule_id)
    return ids


def rest_get(base_url, auth, path):
    # The router's self-signed certificate has no SAN, so it cannot be
    # verified; the Terraform provider runs with insecure=true for the same reason.
    context = ssl.create_default_context()
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    request = urllib.request.Request(f"{base_url}/rest/{path}",
                                     headers={"Authorization": f"Basic {auth}"})
    with urllib.request.urlopen(request, timeout=20, context=context) as response:
        return json.load(response)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--env-file", required=True)
    args = parser.parse_args()

    try:
        state = json.load(sys.stdin)
    except json.JSONDecodeError as error:
        print(f"Could not parse Terraform state from stdin: {error}", file=sys.stderr)
        return 2
    ids = managed_ids(state)
    if not ids["routeros_ip_firewall_filter"]:
        print("State has no routeros_ip_firewall_filter rules; refusing to report "
              "every live rule as unmanaged.", file=sys.stderr)
        return 2

    env = read_env(args.env_file)
    base_url = env["TF_VAR_mikrotik_url"].rstrip("/")
    auth = base64.b64encode(
        f"{env['TF_VAR_mikrotik_user']}:{env['TF_VAR_mikrotik_password']}".encode()).decode()

    unmanaged = []
    for path, resource_type in TABLES.items():
        try:
            rules = rest_get(base_url, auth, path)
        except Exception as error:  # noqa: BLE001 -- any read failure is reported the same way
            print(f"GET /rest/{path} failed: {error}", file=sys.stderr)
            return 2
        checked = 0
        for rule in rules:
            if rule.get("dynamic") == "true":
                continue
            checked += 1
            if rule[".id"] not in ids[resource_type]:
                unmanaged.append((path, rule))
        print(f"/{path}: {checked} static rules, {len(ids[resource_type])} in state")

    if not unmanaged:
        print("Every static firewall rule on the router is in Terraform state.")
        return 0
    print(f"\n{len(unmanaged)} firewall rule(s) not managed by Terraform:")
    for path, rule in unmanaged:
        fields = " ".join(f"{k}={rule[k]!r}" for k in SHOWN_FIELDS if k in rule)
        print(f"  /{path} {rule['.id']} {fields}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
