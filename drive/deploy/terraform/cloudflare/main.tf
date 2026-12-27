locals {
  team_domain = "${var.access_team_name}.cloudflareaccess.com"

  # Callbacks the MCP portal uses for this server's Access app (Managed OAuth):
  # the dashboard one for the one-time admin authorization, the portal one for
  # each user's own authorization (servers[].on_behalf = true in the portal).
  portal_redirect_uris = [
    "https://dash.cloudflare.com/${var.account_id}/one/access-controls/ai-controls/mcp-server/oauth-callback/${var.mcp_server_id}",
    "https://${var.portal_hostname}/servers-callback",
  ]
}

# --- Tunnel -------------------------------------------------------------------

resource "random_bytes" "tunnel_secret" {
  length = 32
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "unifi_drive_mcp" {
  account_id    = var.account_id
  name          = "unifi-drive-mcp"
  config_src    = "cloudflare"
  tunnel_secret = random_bytes.tunnel_secret.base64
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "unifi_drive_mcp" {
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.unifi_drive_mcp.id

  config = {
    ingress = [
      {
        # Only the MCP endpoint is forwarded; everything else falls through
        # to the 404 catch-all below. The origin is the server on loopback
        # in cloudflared's own pod.
        hostname = var.hostname
        path     = "^/mcp$"
        service  = var.origin_service
        origin_request = {
          # cloudflared itself rejects requests without a valid Access token
          # for this application, before they reach the server. The server
          # cannot check the token itself, so this is the only identity check
          # on this hop: keep required = true.
          access = {
            required  = true
            team_name = var.access_team_name
            aud_tag   = [cloudflare_zero_trust_access_application.unifi_drive_mcp.aud]
          }
        }
      },
      {
        service = "http_status:404"
      },
    ]
  }
}

resource "cloudflare_dns_record" "unifi_drive_mcp" {
  zone_id = var.zone_id
  name    = var.hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.unifi_drive_mcp.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
  comment = "unifi-drive-mcp tunnel (managed by Terraform)"
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "unifi_drive_mcp" {
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.unifi_drive_mcp.id
}

# --- Access -------------------------------------------------------------------

resource "cloudflare_zero_trust_access_application" "unifi_drive_mcp" {
  account_id = var.account_id
  name       = "unifi-drive-mcp"
  type       = "self_hosted"
  domain     = var.hostname
  destinations = [
    {
      type = "public"
      uri  = var.hostname
    },
  ]

  session_duration          = "24h"
  app_launcher_visible      = false
  allowed_idps              = length(var.allowed_idp_ids) > 0 ? var.allowed_idp_ids : null
  auto_redirect_to_identity = length(var.allowed_idp_ids) == 1

  # Managed OAuth: Access acts as the OAuth authorization server, so Claude's
  # custom connector can complete the MCP OAuth flow.
  oauth_configuration = {
    enabled = true
    dynamic_client_registration = {
      enabled                = true
      allowed_uris           = distinct(concat(local.portal_redirect_uris, var.oauth_redirect_uris))
      allow_any_on_localhost = false
      allow_any_on_loopback  = false
    }
    grant = {
      session_duration      = var.oauth_session_duration
      access_token_lifetime = var.oauth_access_token_lifetime
    }
  }

  policies = [
    {
      name       = "allow-owner"
      decision   = "allow"
      precedence = 1
      include = [
        for e in var.allowed_emails : {
          email = {
            email = e
          }
        }
      ]
    },
  ]
}

# --- MCP portal registration ----------------------------------------------------
#
# The portal itself (home-mcp.bruner.family, its mcp_portal Access app and DNS)
# lives in homelab-automation, terraform/clouds/cloudflare/mcp-portal
# (home-mcp.tf), which also decides which of this server's tools the portal
# exposes: drive_tool_index and drive_read only. This repo registers
# the server. After the first apply, authorize it once in the dashboard
# (Zero Trust > Access controls > AI controls > MCP Portals > MCP servers);
# until then it has no tool list.

resource "cloudflare_zero_trust_access_ai_controls_mcp_server" "unas" {
  account_id  = var.account_id
  id          = var.mcp_server_id
  name        = var.mcp_server_id
  description = "UniFi Drive (UNAS) MCP server, read-only (managed by Terraform, unifi-mcp/drive)"
  hostname    = "https://${var.hostname}/mcp"
  # Access on the backend hostname is the OAuth provider; the portal signs in
  # as each user, and cloudflared verifies the resulting Access JWT.
  auth_type = "oauth"

  # Set by the portal once the server is authorized and synced. Terraform
  # would otherwise reset them on the next change to this resource.
  lifecycle {
    ignore_changes = [updated_tools, updated_prompts]
  }
}

# Decides who sees this server in a portal. A server needs its own Access
# policy as well as the portal's.
resource "cloudflare_zero_trust_access_application" "unifi_drive_mcp_server" {
  account_id = var.account_id
  name       = "unifi-drive-mcp (portal server ${var.mcp_server_id})"
  type       = "mcp"
  destinations = [
    {
      type          = "via_mcp_server_portal"
      mcp_server_id = cloudflare_zero_trust_access_ai_controls_mcp_server.unas.id
    },
  ]

  # icloud-mail-mcp's portal-server app carries these on the live side;
  # set the same here so applies don't flip them back and forth.
  allowed_idps              = length(var.allowed_idp_ids) > 0 ? var.allowed_idp_ids : null
  auto_redirect_to_identity = length(var.allowed_idp_ids) == 1
  cors_headers = {
    allow_all_headers = true
    allow_all_methods = true
    allow_all_origins = true
  }

  policies = [
    {
      name       = "allow-owner"
      decision   = "allow"
      precedence = 1
      include = [
        for e in var.allowed_emails : {
          email = {
            email = e
          }
        }
      ]
    },
  ]
}
