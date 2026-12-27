#!/usr/bin/env bash
# Smoke test for the Drive image: smoke-test.sh <image>
#
# Runs it as the cluster does (non-root, read-only root filesystem, HTTP on
# loopback, deploy/k8s/config.env as shipped) against an unreachable NAS, then
# checks that it answers MCP initialize for the public Host only, lists exactly
# the tools the portal knows about, and refuses to confirm a write that was not
# previewed.
set -euo pipefail

image=${1:?usage: smoke-test.sh <image>}
host=unifi-drive-mcp.bruner.family
url=http://127.0.0.1:3004/mcp

# Every tool the server lists. The portal (homelab-automation, home-mcp.tf)
# shows a tool that is not named there, so a new one has to be added to both
# places, enabled or disabled, before this passes.
expected_tools='drive_change drive_disrupt drive_load_tools drive_read drive_tool_index'

work=$(mktemp -d)
mkdir "$work/nas"
printf 'smoke-test-password\n' >"$work/nas/password"
chmod 0755 "$work" "$work/nas"
chmod 0644 "$work/nas/password"

# The shipped settings, with an unroutable NAS (TEST-NET-1) and a dummy pin.
# The preview rule is therefore tested as deployed, not as this script sets it.
config=$(dirname "$0")/../deploy/k8s/config.env
grep -vE '^UNIFI_DRIVE_(HOST|SSL_FINGERPRINT)=' "$config" >"$work/config.env"

cid=$(docker run -d --network host --read-only \
    --tmpfs /tmp:rw,size=64m,mode=1777 \
    --cap-drop ALL --security-opt no-new-privileges \
    -v "$work/nas:/run/secrets/nas:ro" \
    --env-file "$work/config.env" \
    -e UNIFI_DRIVE_HOST=192.0.2.1 \
    -e UNIFI_DRIVE_SSL_FINGERPRINT="$(printf 'AA:%.0s' {1..31})AA" \
    -e UNIFI_DRIVE_USERNAME=smoke \
    -e UNIFI_DRIVE_PASSWORD_FILE=/run/secrets/nas/password \
    "$image")
trap 'docker logs "$cid" 2>&1 | tail -n 40; docker rm -f "$cid" >/dev/null; rm -rf "$work"' EXIT

fail() { echo "$*" >&2; exit 1; }

[ "$(docker exec "$cid" id -u)" = 65532 ] || fail "image does not run as 65532"

for _ in $(seq 1 30); do
    curl -s -o /dev/null "$url" && break
    sleep 1
done

accept='Accept: application/json, text/event-stream'
json='Content-Type: application/json'

rpc() { # rpc <json> [session-id]: prints the last SSE data line
    local headers=(-H "Host: $host" -H "$json" -H "$accept")
    [ -n "${2:-}" ] && headers+=(-H "Mcp-Session-Id: $2" -H 'MCP-Protocol-Version: 2025-11-25')
    curl -fsS --max-time 20 -X POST "$url" "${headers[@]}" -d "$1" -D "$work/headers" | sed -n 's/^data: //p' | tail -n 1
}

init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"smoke","version":"0"}}}'

code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$url" -H 'Host: other.example' -H "$json" -H "$accept" -d "$init")
[ "$code" = 421 ] || fail "a foreign Host header got $code, expected 421"

rpc "$init" | jq -e '.result.serverInfo.name' || fail "initialize failed"
sid=$(tr -d '\r' <"$work/headers" | awk -F': ' 'tolower($1)=="mcp-session-id"{print $2}')
[ -n "$sid" ] || fail "no MCP session id"
curl -fsS -o /dev/null -X POST "$url" -H "Host: $host" -H "$json" -H "$accept" \
    -H "Mcp-Session-Id: $sid" -H 'MCP-Protocol-Version: 2025-11-25' \
    -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'

tools=$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' "$sid" | jq -r '[.result.tools[].name] | sort | join(" ")')
[ "$tools" = "$expected_tools" ] || fail "tools/list changed: got '$tools', expected '$expected_tools'"

call() { # call <meta-tool> <tool> <arguments-json>: prints the result text
    rpc "$(jq -nc --arg m "$1" --arg t "$2" --argjson a "$3" \
        '{jsonrpc:"2.0",id:3,method:"tools/call",params:{name:$m,arguments:{tool:$t,arguments:$a}}}')" "$sid" \
        | jq -r '.result.content[0].text'
}

# Every write tool, confirmed without a preview_token, with arguments that pass
# validation, so what refuses it is the preview rule and not a bad argument.
declare -A writes=(
    [drive_set_file_service]='{"service":"nfs","enabled":false,"confirm":true}'
    [drive_add_nfs_connection]='{"client":"192.0.2.9","shared_drives":[{"id":"smoke","permission":"ro"}],"confirm":true}'
    [drive_update_nfs_connection]='{"client":"192.0.2.9","async_writes":true,"confirm":true}'
    [drive_remove_nfs_connection]='{"client":"192.0.2.9","confirm":true}'
    [drive_create_shared_drive]='{"name":"smoke","storage_pool_id":"smoke","confirm":true}'
)
index=$(rpc '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"drive_tool_index","arguments":{}}}' "$sid" \
    | jq -r '.result.content[0].text')
indexed=$(jq -r '[.tools[] | select(.run_with and .run_with != "drive_read") | .name] | sort | join(" ")' <<<"$index")
known=$(printf '%s\n' "${!writes[@]}" | sort | paste -sd' ' -)
[ "$indexed" = "$known" ] || fail "the write tools changed: got '$indexed', this test knows '$known'"

for tool in "${!writes[@]}"; do
    meta=$(jq -r --arg t "$tool" '.tools[] | select(.name == $t) | .run_with' <<<"$index")
    out=$(call "$meta" "$tool" "${writes[$tool]}")
    jq -e '.success == false and .refused == "preview_required"' <<<"$out" >/dev/null \
        || fail "$tool was not refused for lack of a preview: $out"
    out=$(call drive_read "$tool" "${writes[$tool]}")
    grep -q 'wrong_tool' <<<"$out" || fail "drive_read did not refuse $tool: $out"
    echo "refused without a preview: $tool"
done

echo "smoke test passed"
