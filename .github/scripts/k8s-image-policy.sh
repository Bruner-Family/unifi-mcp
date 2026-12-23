#!/usr/bin/env bash
# Every image that reaches the cluster must be pinned by digest. Reads rendered
# manifests on stdin. Adapted from quant-platform's D11 policy.
#
# cloudflared is exempt while it matches the other tunnels' tag pin; pin its digest
# here and in deploy/k8s/unifi-mcp.yaml together.
set -euo pipefail

exempt=(
    "cloudflare/cloudflared:2026.10.3"
)

images=$(
    grep -oE '^[[:space:]]*-?[[:space:]]*image:[[:space:]]*[^[:space:]]+' \
        | sed -E 's/.*image:[[:space:]]*//; s/^["'\'']//; s/["'\'']$//' \
        | sort -u || true
)

if [ -z "$images" ]; then
    echo "no image references found in the rendered output; refusing" >&2
    exit 1
fi

unpinned=$(printf '%s\n' "$images" | grep -vE '@sha256:[0-9a-f]{64}$' || true)
for image in "${exempt[@]}"; do
    unpinned=$(printf '%s\n' "$unpinned" | grep -vFx "$image" || true)
done

if [ -n "$unpinned" ]; then
    echo "rendered output contains images not pinned by digest; refusing:" >&2
    printf '%s\n' "$unpinned" | sed 's/^/  /' >&2
    exit 1
fi
