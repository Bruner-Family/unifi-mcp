# UniFi Drive MCP server

The `unifi-drive-mcp` server from
[sirkirby/unifi-mcp](https://github.com/sirkirby/unifi-mcp) (`apps/drive`,
beta), packaged like the Network server in the repo root. Through it Claude can
read the UNAS's storage pools, disk health, shared drives, snapshots, users and
logs, and change its file services and NFS clients. It cannot open or list
files, and it has no tool to delete a shared drive, a pool or any data.

```
Claude ─▶ home-mcp.bruner.family (MCP portal, Access, Anthropic-only WAF rule)
       ─▶ unifi-drive-mcp.bruner.family (Access app, Managed OAuth)
       ─▶ tunnel unifi-drive-mcp ─▶ pod unifi-drive-mcp
            cloudflared (checks the Access JWT, forwards ^/mcp$ only)
            └▶ 127.0.0.1:3004 unifi-drive-mcp (writes previewed, lazy tools)
                 └▶ UNAS :443 (its own local account, pinned cert)
```

## Writes

| Tool | Runs through | What it does |
| --- | --- | --- |
| `drive_create_shared_drive` | `drive_change` | Adds an empty shared drive |
| `drive_set_file_service` | `drive_disrupt` | Turns SMB, NFS or Time Machine on or off |
| `drive_add_nfs_connection` | `drive_disrupt` | Lets a new client mount shared drives |
| `drive_update_nfs_connection` | `drive_disrupt` | Changes a client's shared drives or async writes |
| `drive_remove_nfs_connection` | `drive_disrupt` | Stops a client from mounting anything |

Every write is previewed first, and a confirmed write must carry the
`preview_token` from its own preview, which expires after five minutes
(`UNIFI_DRIVE_TOOL_PERMISSION_MODE`, `UNIFI_DRIVE_REQUIRE_PREVIEW_TOKEN`). CI
refuses to merge without both, and the smoke test checks that each write is
refused when it was not previewed.

The cluster's own storage is NFS on this NAS. Turning NFS off, or removing a
node's NFS client, takes the workloads that mount it down.

Drive keeps all NFS clients in one list and an NFS write sends the whole list,
so check that the preview names every other client as unchanged.

To go back to read-only, set `UNIFI_DRIVE_READ_ONLY=true` in
`deploy/k8s/config.env`. To narrow writes instead, set
`UNIFI_POLICY_DRIVE_<CATEGORY>_<ACTION>=false` for what should stay off, or hide
`drive_change` or `drive_disrupt` in the portal (homelab-automation,
`home-mcp.tf`).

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
  model, may break a call. Unknown fields are left out rather than failing.
- On our UNAS Pro (UniFi OS 6.0.20, Drive 4.7.13) the shared drive list leaves
  out `k8s`, though reading it by ID works. Upstream checks NFS changes against
  that list, so it would refuse to add or update a client that has `k8s`, which
  is every cluster node. `patches/nfs_hidden_shares.py` changes that in the
  image build: an ID missing from the list is read by itself and accepted if it
  is a shared drive. Personal drives and unknown IDs are still refused.
- `drive_list_shared_drives` still leaves `k8s` out. Its ID is in
  `drive_list_nfs_connections`. A `drive_create_shared_drive` preview checks the
  same list, so it doesn't warn that the name `k8s` is taken.
- `drive_list_users` returns the NAS users' names and email addresses, and logs
  can name files and people. Nothing of that reaches this repo.

## Bumping the server

```sh
# edit the version in drive/requirements.in, then, in drive/:
uv pip compile requirements.in --generate-hashes \
  --python-version 3.13 --python-platform x86_64-manylinux_2_28 \
  --no-header -o requirements.txt
```

The image build stops if the release changes the file that
`patches/nfs_hidden_shares.py` edits. If upstream now accepts drives that the
list leaves out, delete the patch, its lines in `Dockerfile` and
`.dockerignore`, and its place in the workflows, but keep the test. Otherwise
update the patch and its checksum.

The smoke test fails if the server lists a new tool or gains a write. Add it to
the test and to `home-mcp.tf` (the portal shows tools it has not been told
about), then merge.

## First deploy

Steps marked **(you)** need your accounts or your cluster. No new repository
secrets or variables are needed.

1. **(you)** On the UNAS's own UniFi OS page (not the gateway), **Admins &
   Users**: add a local user for this server only, **Restrict to local access
   only**, as an administrator, which writes need.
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
   op item create --vault lab --category password --title unifi-drive-mcp-tunnel \
     "token[password]=$(terraform -chdir=drive/deploy/terraform/cloudflare output -raw tunnel_token)"
   ```

6. **(you)** Merge the homelab-k8s PR and run `kubectl apply -k bootstrap/root`.
   `kubectl -n unifi-drive-mcp get pods` should show both containers ready.
7. **(you)** Zero Trust > Access controls > AI controls > MCP Portals > MCP
   servers: authorize `unas` once.
8. Merge the homelab-automation PR that adds `unas` to the portal, then
   reconnect the home-mcp connector in Claude.

## Checks once live

- [ ] The portal shows `unas_drive_tool_index`, `unas_drive_read`,
      `unas_drive_change` and `unas_drive_disrupt`, and not `drive_load_tools`.
- [x] `drive_read` with `drive_get_system_info` and `drive_list_storage_pools`
      returns the UNAS's real data.
- [ ] A write without `confirm` returns a preview and a `preview_token`, and
      changes nothing.
- [ ] `curl -sI https://unifi-drive-mcp.bruner.family/mcp` without a token never
      reaches the server.
- [ ] The Network server's tools still work.
