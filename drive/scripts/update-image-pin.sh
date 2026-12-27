#!/usr/bin/env bash
# Pin drive/deploy/k8s to a published image: update-image-pin.sh <tag> <sha256:digest>
set -euo pipefail

target=drive/deploy/k8s/unifi-drive-mcp.yaml
repo=ghcr.io/bruner-family/unifi-drive-mcp

fail() {
    echo "$*" >&2
    exit 1
}

[ "$#" -eq 2 ] || fail "usage: $0 <tag> <sha256:digest>"
tag=$1
digest=$2

[[ "$tag" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || fail "invalid tag '$tag'"
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || fail "expected a sha256 digest, got '$digest'"

count=$(grep -cE "^[[:space:]]*image: ${repo//./[.]}:" "$target" || true)
[ "$count" = 1 ] || fail "expected one $repo image line in $target, found $count"

IMAGE_REF="$repo:$tag@$digest" perl -pi -e '
    s{^(\s*image: )ghcr[.]io/bruner-family/unifi-drive-mcp:\S+$}{$1$ENV{IMAGE_REF}};
' "$target"

grep -Fq "image: $repo:$tag@$digest" "$target" || fail "$target was not updated"
echo "pinned $target to $repo:$tag@$digest"
