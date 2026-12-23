# First deploy

Steps marked **(you)** need your accounts or your cluster. Run them in order.

## 1. Console account (you)

1. In UniFi OS, **Admins & Users**, add a local user for this server only:
   **Restrict to local access only**, an admin role for Network (writes are
   on), no access to Protect, Access or other apps.
2. Read the console's certificate fingerprint from a machine on your LAN:

   ```sh
   openssl s_client -connect <console>:443 </dev/null 2>/dev/null \
     | openssl x509 -noout -fingerprint -sha256
   ```

3. In 1Password, vault `lab`, create item `unifi-mcp-controller` with fields
   `username` and `password`.
4. Put the console address and the fingerprint in `deploy/k8s/config.env`
   (`UNIFI_NETWORK_HOST`, `UNIFI_NETWORK_SSL_FINGERPRINT`) in a PR.

## 2. Repository settings (you)

Same shape as icloud-mail-mcp; values can be reused where noted.

| Kind | Name | Value |
| --- | --- | --- |
| Secret | `GOOGLE_CREDENTIALS` | Same key as icloud-mail-mcp; state goes to `terraform/unifi-mcp` |
| Secret | `CLOUDFLARE_API_TOKEN` | A token for this repo, with the same permissions as icloud-mail-mcp's (Account: Cloudflare Tunnel Edit, Access: Apps and Policies Edit, MCP Portals Edit; Zone bruner.family: DNS Edit). No WAF permission is needed |
| Secret | `CLOUDFLARE_ACCOUNT_ID` | Same as icloud-mail-mcp |
| Secret | `CLOUDFLARE_ZONE_ID` | bruner.family |
| Secret | `IMAGE_PIN_BOT_PRIVATE_KEY` | The pin bot App's key; install the App on this repo |
| Secret | `MCP_ALLOWED_EMAILS` | JSON list with your address. A secret here, not a variable as in icloud-mail-mcp, because this repo is public |
| Variable | `TF_STATE_BUCKET` | Same bucket as icloud-mail-mcp |
| Variable | `MCP_HOSTNAME` | `unifi-mcp.bruner.family` |
| Variable | `CF_ACCESS_TEAM_NAME` | `bruner-homelab` |
| Variable | `CF_ACCESS_IDP_IDS` | JSON list with the Pocket ID IdP |
| Variable | `IMAGE_PIN_BOT_APP_ID` | The pin bot App's ID |

Add a `production` environment (with yourself as reviewer if you want an
approval gate before each apply).

Because the repo is public:

- **Settings > Actions > General**: set fork pull request workflows to
  **Require approval for all external contributors**. Fork PRs never get
  secrets (the plan job also skips them), but this stops strangers' code
  from running on your runners unreviewed.
- **Packages**: the first `images` run creates `ghcr.io/bruner-family/unifi-mcp`.
  Its visibility doesn't matter to the cluster (the pod pulls with the
  existing `ghcr-pull` secret either way); make it public only if you want to.
- `config.env` (console address, certificate fingerprint) and every PR's
  Terraform plan are public. Plans go through `redact-terraform.awk`, and
  `allowed_emails` is a sensitive variable, so no address is printed.

## 3. Cloudflare

1. Merge the PR that adds `deploy/terraform`, or run the `terraform` workflow
   by hand. It creates the tunnel, DNS record, backend Access app and the
   `unifi` MCP server registration.
2. **(you)** Save the `tunnel_token` output to 1Password, from a local
   `terraform init` with the same backend
   (`-backend-config="prefix=terraform/unifi-mcp"`):

   ```sh
   terraform -chdir=deploy/terraform/cloudflare output -raw tunnel_token \
     | op item create --vault lab --category password --title unifi-mcp-tunnel 'token[password]=-'
   ```
3. **(you)** Zero Trust > Access controls > AI controls > MCP Portals > MCP
   servers: authorize `unifi` once.
4. homelab-automation: uncomment `unifi` in `local.home_servers`
   (`terraform/clouds/cloudflare/mcp-portal/home-mcp.tf`) and merge.

## 4. Image

Merging to main runs `images`: build, smoke test, scan, publish to
`ghcr.io/bruner-family/unifi-mcp`, then the pin bot commits the digest. Until
the first pin, `deploy/k8s/unifi-mcp.yaml` points at a placeholder digest and
the pod cannot pull.

## 5. Cluster (you)

1. Merge the homelab-k8s PR that adds `bootstrap/root/unifi-mcp-app.yaml`.
2. `kubectl apply -k bootstrap/root` (bootstrap/root is not ArgoCD-managed).
3. The repo is public, so ArgoCD needs no credentials for it.
4. `kubectl -n unifi-mcp get pods`: both containers ready.

## 6. Claude (you)

1. **Customize > Connectors > Add custom connector**:
   `https://home-mcp.bruner.family/mcp`, sign in with Pocket ID.
2. Set the UniFi tools to **Ask** before each call if you want a prompt every
   time.
3. Run `docs/tests.md`.
