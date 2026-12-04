#!/usr/bin/env bash
# Point k8s/kustomization.yaml at a published image.
#   ./scripts/set-image.sh ghcr.io/<owner>/<repo> sha-abc1234
#   ./scripts/set-image.sh ghcr.io/<owner>/<repo> 1.0.0
set -euo pipefail
cd "$(dirname "$0")/.."

name="${1:?usage: $0 <image-name> <tag>}"
tag="${2:?usage: $0 <image-name> <tag>}"
name="$(echo "$name" | tr '[:upper:]' '[:lower:]')"   # GHCR names are lowercase

python3 - "$name" "$tag" <<'EOF'
import re, sys, pathlib
name, tag = sys.argv[1], sys.argv[2]
p = pathlib.Path("k8s/kustomization.yaml")
s = p.read_text()
s = re.sub(r"(newName:\s*).*", rf"\g<1>{name}", s, count=1)
s = re.sub(r"(newTag:\s*).*", rf"\g<1>{tag}", s, count=1)
p.write_text(s)
EOF
grep -A2 "name: shortly$" k8s/kustomization.yaml
