#!/usr/bin/env bash
# CI validates with the terraform_version pins in ci.yml; plan/apply/drift run the
# toolbox image from ansible/roles/atlantis/files/Dockerfile. Both must be the same.
set -euo pipefail
cd "$(dirname "$0")/.."
toolbox=$(sed -nE 's|^FROM hashicorp/terraform:([0-9.]+)@.*|\1|p' ansible/roles/atlantis/files/Dockerfile)
[ -n "$toolbox" ] || { echo "no hashicorp/terraform FROM line in ansible/roles/atlantis/files/Dockerfile" >&2; exit 1; }
bad=$(grep -nE 'terraform_version:' .github/workflows/ci.yml | grep -vE "terraform_version: \"?v?${toolbox//./\\.}\"?\s*$" || true)
[ -z "$bad" ] || { echo "ci.yml terraform_version differs from the toolbox ($toolbox):" >&2; echo "$bad" >&2; exit 1; }
echo "terraform $toolbox in CI and toolbox"
