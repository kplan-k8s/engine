#!/usr/bin/env bash
# Validate the rendered example manifests against Kubernetes and CRD JSON schemas (strict mode:
# unknown fields are errors). Requires kubeconform and network access to the schema locations.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
K8S_VERSION="${K8S_VERSION:-1.35.0}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

python3 "$ROOT/scripts/golden.py" --out "$OUT" >/dev/null || true
ls "$OUT"/*.yaml >/dev/null 2>&1 || { echo "no rendered manifests" >&2; exit 1; }

kubeconform -strict -summary -output text \
  -kubernetes-version "$K8S_VERSION" \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
  "$OUT"/*.yaml
