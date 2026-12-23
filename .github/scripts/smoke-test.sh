#!/usr/bin/env bash
# Smoke test for the image: smoke-test.sh <image>
#
# Runs it as the cluster does (non-root, read-only root filesystem, HTTP on
# loopback, read-only mode) against an unreachable console, then checks that
# it answers MCP initialize for the public Host only, lists the meta-tools,
# and refuses a write.
set -euo pipefail

image=${1:?usage: smoke-test.sh <image>}
host=unifi-mcp.bruner.family
url=http://127.0.0.1:3000/mcp
secrets=$(mktemp -d)
printf 'smoke-test-password\n' >"$secrets/password"
chmod 0755 "$secrets"
chmod 0644 "$secrets/password"

cid=$(docker run -d --network host --read-only \
    --tmpfs /tmp:rw,size=64m,mode=1777 \
    --cap-drop ALL --security-opt no-new-privileges \
    -v "$secrets:/run/secrets/controller:ro" \
    -e UNIFI_NETWORK_HOST=192.0.2.1 \
    -e UNIFI_NETWORK_USERNAME=smoke \
    -e UNIFI_NETWORK_PASSWORD_FILE=/run/secrets/controller/password \
    -e UNIFI_NETWORK_READ_ONLY=true \
    -e UNIFI_REQUIRE_PREVIEW_TOKEN=true \
    -e UNIFI_TOOL_REGISTRATION_MODE=lazy \
    -e UNIFI_MCP_HTTP_ENABLED=true \
    -e UNIFI_MCP_STDIO_ENABLED=false \
    -e UNIFI_MCP_HOST=127.0.0.1 \
    -e UNIFI_MCP_ALLOWED_HOSTS="$host" \
    "$image")
trap 'docker logs "$cid" 2>&1 | tail -n 40; docker rm -f "$cid" >/dev/null; rm -rf "$secrets"' EXIT

[ "$(docker exec "$cid" id -u)" = 65532 ] || { echo "image does not run as 65532" >&2; exit 1; }

for _ in $(seq 1 30); do
    curl -s -o /dev/null "$url" && break
    sleep 1
done

rpc() { # rpc <json> [session-id]: prints the last SSE data line or the JSON body
    local headers=(-H "Host: $host" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
    [ -n "${2:-}" ] && headers+=(-H "Mcp-Session-Id: $2" -H 'MCP-Protocol-Version: 2025-11-25')
    curl -fsS -X POST "$url" "${headers[@]}" -d "$1" -D /tmp/smoke-headers | sed -n 's/^data: //p' | tail -n 1
}

init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"smoke","version":"0"}}}'

code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$url" -H 'Host: other.example' \
    -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -d "$init")
[ "$code" = 421 ] || { echo "a foreign Host header got $code, expected 421" >&2; exit 1; }

rpc "$init" >/tmp/smoke-init.json
jq -e '.result.serverInfo.name' /tmp/smoke-init.json
sid=$(tr -d '\r' </tmp/smoke-headers | awk -F': ' 'tolower($1)=="mcp-session-id"{print $2}')
[ -n "$sid" ] || { echo "no MCP session id" >&2; exit 1; }
curl -fsS -o /dev/null -X POST "$url" -H "Host: $host" -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' -H "Mcp-Session-Id: $sid" \
    -H 'MCP-Protocol-Version: 2025-11-25' -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'

rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' "$sid" \
    | jq -e '[.result.tools[].name] | index("unifi_read") and index("unifi_tool_index")' >/dev/null

rpc '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"unifi_change","arguments":{"tool":"unifi_create_backup","arguments":{"confirm":true}}}}' "$sid" \
    | jq -e '.result.content[0].text | test("read-only mode")' >/dev/null

echo "smoke test passed"
