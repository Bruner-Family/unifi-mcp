# UniFi Drive MCP server (read-only)

The `unifi-drive-mcp` server from
[sirkirby/unifi-mcp](https://github.com/sirkirby/unifi-mcp) (`apps/drive`,
beta), packaged like the Network server in the repo root. Through it Claude can
read the UNAS's storage pools, disk health, shared drives, snapshots, users and
logs. It cannot open or list files, and it cannot change anything.

```
Claude ─▶ home-mcp.bruner.family (MCP portal, Access, Anthropic-only WAF rule)
       ─▶ unifi-drive-mcp.bruner.family (Access app, Managed OAuth)
       ─▶ tunnel unifi-drive-mcp ─▶ pod unifi-drive-mcp
            cloudflared (checks the Access JWT, forwards ^/mcp$ only)
            └▶ 127.0.0.1:3004 unifi-drive-mcp (read-only, lazy tools)
                 └▶ UNAS :443 (its own local account, pinned cert)
```

## What keeps it read-only

1. `UNIFI_DRIVE_READ_ONLY=true` in `deploy/k8s/config.env` refuses all five
   write tools. CI refuses to merge without it, and the smoke test calls each
   write against the shipped config.
2. The policy gates in the same file deny create, update and delete on their
   own, so flipping the first setting alone still changes nothing.
3. The portal shows `drive_tool_index` and `drive_read` only, and `drive_read`
   refuses write tools (homelab-automation, `home-mcp.tf`).
4. The NAS account itself should have the least access that can open Drive.

## Why it is separate from the Network server

Its own image, pod, NAS account, tunnel and Terraform state, in one repo:

- The Network server has full control of the network. Sharing a pod would put
  the NAS login beside it, and restart it with every Drive release.
- The server listens on loopback with no Service because the cluster's CNI does
  not enforce NetworkPolicy, so a shared tunnel would mean a shared pod.
- A Drive change can't plan or apply the Network server's Cloudflare stack.
- Staying in this repo reuses its secrets, `production` approval and pin bot.

## Notes

- UniFi Drive has no published API. Upstream read the endpoints from the Drive
  web app on a UNAS Pro 8 with UniFi OS 5.0.12, so a firmware update, or another
  model, may break a read. Unknown fields are left out rather than failing.
- `drive_list_users` returns the NAS users' names and email addresses, and logs
  can name files and people. Nothing of that reaches this repo.

## Bumping the server

```sh
# edit the version in drive/requirements.in, then, in drive/:
uv pip compile requirements.in --generate-hashes \
  --python-version 3.13 --python-platform x86_64-manylinux_2_28 \
  --no-header -o requirements.txt
```

The smoke test fails if the server lists a new tool or gains a write. Add it to
the test and to `home-mcp.tf` (the portal shows tools it has not been told
about), then merge.

## First deploy

Steps marked **(you)** need your accounts or your cluster. No new repository
secrets or variables are needed.

1. **(you)** On the UNAS's own UniFi OS page (not the gateway), **Admins &
   Users**: add a local user for this server only, **Restrict to local access
   only**, with view-only access to Drive if the page offers it.
2. **(you)** 1Password, vault `lab`: item `unifi-drive-mcp-nas` with fields
   `username` and `password`.
3. **(you)** Read the UNAS's certificate fingerprint; it goes in
   `deploy/k8s/config.env`:

   ```sh
   openssl s_client -connect 192.168.10.5:443 </dev/null 2>/dev/null \
     | openssl x509 -noout -fingerprint -sha256
   ```

4. Merge the PR that adds `drive/` and approve the `production` apply. It
   creates the tunnel, DNS record, Access apps and the `unas` MCP server
   registration, and publishes the image.
5. **(you)** Save the tunnel token to 1Password:

   ```sh
   terraform -chdir=drive/deploy/terraform/cloudflare init \
     -backend-config="bucket=<TF_STATE_BUCKET>" -backend-config="prefix=terraform/unifi-drive-mcp"
   terraform -chdir=drive/deploy/terraform/cloudflare output -raw tunnel_token \
     | op item create --vault lab --category password --title unifi-drive-mcp-tunnel 'token[password]=-'
   ```

6. **(you)** Merge the homelab-k8s PR and run `kubectl apply -k bootstrap/root`.
   `kubectl -n unifi-drive-mcp get pods` should show both containers ready.
7. **(you)** Zero Trust > Access controls > AI controls > MCP Portals > MCP
   servers: authorize `unas` once.
8. Merge the homelab-automation PR that adds `unas` to the portal, then
   reconnect the home-mcp connector in Claude.

## Checks once live

- [ ] The portal shows `unas_drive_tool_index` and `unas_drive_read`, and not
      `drive_change`, `drive_disrupt` or `drive_load_tools`.
- [ ] `drive_read` with `drive_get_system_info` and `drive_list_storage_pools`
      returns the UNAS's real data.
- [ ] `curl -sI https://unifi-drive-mcp.bruner.family/mcp` without a token never
      reaches the server.
- [ ] The Network server's tools still work.
