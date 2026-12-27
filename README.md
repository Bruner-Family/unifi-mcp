# unifi-mcp

> Public repo. Nothing secret lives here: credentials come from 1Password,
> email addresses are refused by CI, and Terraform output is redacted before
> it reaches a log or a PR comment.

The UniFi Network MCP server from [sirkirby/unifi-mcp](https://github.com/sirkirby/unifi-mcp),
packaged for the homelab cluster and reached by Claude through the
`home-mcp.bruner.family` MCP portal. This repo holds no server code: it builds
the upstream PyPI release into a hardened image, deploys it, and wires it to
Cloudflare.

It can read and change the network. Every write is previewed first and needs
the token from its own preview to go through (`UNIFI_REQUIRE_PREVIEW_TOKEN`),
and tools that erase data stay off. The portal exposes every meta-tool,
including `unifi_change` and `unifi_disrupt`.

```
Claude ─▶ home-mcp.bruner.family (MCP portal, Access, Anthropic-only WAF rule)
       ─▶ unifi-mcp.bruner.family (Access app, Managed OAuth)
       ─▶ tunnel unifi-mcp ─▶ pod unifi-mcp
            cloudflared (checks the Access JWT, forwards ^/mcp$ only)
            └▶ 127.0.0.1:3000 unifi-network-mcp (writes previewed, lazy tools)
                 └▶ UniFi console :443 (local admin account, pinned cert)
```

The server cannot verify a Cloudflare Access token itself, so cloudflared runs
in the same pod and enforces it (`origin_request.access.required` in
`deploy/terraform`), and the server listens on loopback with no Service. The
cluster's CNI (flannel) does not enforce NetworkPolicy, so nothing else in the
cluster can reach the server only because it is on loopback.

## Drive server

`drive/` holds a second, separate server for the UNAS: UniFi Drive, writes
previewed, with its own image, pod, tunnel and Terraform state. See
[drive/README.md](drive/README.md). Everything below is the Network server.

## Layout

| Path | What |
| --- | --- |
| `Dockerfile`, `requirements.in`, `requirements.txt` | Image: `unifi-network-mcp` from PyPI, every dependency hash-pinned, wheels only, runs as 65532 |
| `deploy/k8s` | Namespace, Deployment (server + cloudflared sidecar), 1Password items, NetworkPolicy, `config.env` |
| `deploy/argocd` | The Application, copied into homelab-k8s `bootstrap/root` |
| `deploy/terraform/cloudflare` | Tunnel, DNS, backend Access app, MCP server registration |
| `.github/workflows` | `ci` (lock and smoke test), `images` (scan, publish, pin), `k8s`, `terraform` |
| `drive/`, `.github/workflows/drive-*` | The Drive server and its workflows |
| `docs/delivery.md` | First deploy, step by step |
| `docs/tests.md` | Checks to run once it is live |

## Bumping the server

Upstream releases often, so each bump is one reviewed PR:

```sh
# edit the version in requirements.in, then:
uv pip compile requirements.in --generate-hashes \
  --python-version 3.13 --python-platform x86_64-manylinux_2_28 \
  --no-header -o requirements.txt
```

Before merging, read the upstream `CHANGELOG.md` for new write tools, changed
defaults and renamed variables. On merge, `images` builds, smoke-tests, scans
and publishes the image, and the pin bot commits the digest to
`deploy/k8s/unifi-mcp.yaml`, which ArgoCD deploys.

## Writes

Writes are on (`UNIFI_NETWORK_READ_ONLY=false`). To narrow them, set
`UNIFI_POLICY_NETWORK_<CATEGORY>_<ACTION>=false` for what should stay off, or
hide `unifi_disrupt` in the portal (homelab-automation, `home-mcp.tf`). To go
back to read-only, set `UNIFI_NETWORK_READ_ONLY=true`; the console account can
then drop back to View Only.
