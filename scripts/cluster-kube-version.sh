#!/usr/bin/env bash
# Kubernetes version of the pinned k3s release (v1.36.7+k3s1 -> 1.36.7).
# --minor: vendored schema version (1.36.0); fails if that directory is missing.
set -euo pipefail
cd "$(dirname "$0")/.."
v=$(sed -nE 's/^\s*k3s_version:\s*"?v([0-9]+\.[0-9]+\.[0-9]+)\+.*/\1/p' ansible/k3s-cluster/inventory.yml | head -1)
[ -n "$v" ] || { echo "no k3s_version in ansible/k3s-cluster/inventory.yml" >&2; exit 1; }
if [ "${1:-}" = "--minor" ]; then
  m="${v%.*}.0"
  [ -d "ci/kubeconform-schemas/v$m-standalone" ] || {
    echo "ci/kubeconform-schemas/v$m-standalone is missing; vendor the schemas for the pinned k3s minor (see its README)" >&2
    exit 1
  }
  echo "$m"
else
  echo "$v"
fi
