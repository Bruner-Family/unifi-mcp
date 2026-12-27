variable "account_id" {
  description = "Cloudflare account ID."
  type        = string
}

variable "zone_id" {
  description = "Zone ID for the domain that holds the MCP hostname."
  type        = string
}

variable "zone_name" {
  description = "Name of the zone that zone_id points to. Used only to check that hostname belongs to it."
  type        = string
  default     = "bruner.family"
}

variable "hostname" {
  description = "Public hostname for the MCP server, e.g. unifi-drive-mcp.bruner.family. Must sit one level under zone_name."
  type        = string

  # If the hostname isn't in the zone, Cloudflare appends the zone name to the
  # DNS record (unifi-drive-mcp.example.com.bruner.family) while the tunnel route and
  # Access app use the hostname as given, so nothing resolves. One level deep
  # because Universal SSL does not cover deeper names on a full-setup zone.
  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?\\.${replace(var.zone_name, ".", "\\.")}$", var.hostname))
    error_message = "hostname must be a single label under zone_name (for example unifi-drive-mcp.bruner.family). Check TF_VAR_hostname in drive-terraform.yml against CLOUDFLARE_ZONE_ID."
  }
}

variable "access_team_name" {
  description = "Zero Trust team name (the <team> in <team>.cloudflareaccess.com)."
  type        = string
}

variable "allowed_emails" {
  description = "Identities allowed through Access. Sensitive so they stay out of plan output, which this public repo posts on PRs."
  type        = list(string)
  sensitive   = true

  validation {
    condition     = length(var.allowed_emails) > 0
    error_message = "allowed_emails must contain at least one address."
  }
}

variable "allowed_idp_ids" {
  description = <<-EOT
    Identity provider IDs users may sign in with. Use a passkey-protected IdP,
    not one-time PIN.
    With exactly one entry, users are sent straight to it.
  EOT
  type        = list(string)
  default     = []
}

variable "origin_service" {
  description = "Where cloudflared forwards /mcp. cloudflared runs in the server's own pod, so this is loopback."
  type        = string
  default     = "http://127.0.0.1:3004"
}

variable "oauth_redirect_uris" {
  description = "Redirect URIs allowed for OAuth dynamic client registration (Managed OAuth)."
  type        = list(string)
  default     = ["https://claude.ai/api/mcp/auth_callback"]
}

variable "oauth_session_duration" {
  description = "How long Claude's OAuth grant (refresh token) stays valid."
  type        = string
  default     = "336h" # 14 days
}

variable "oauth_access_token_lifetime" {
  description = "Lifetime of each OAuth access token issued to Claude."
  type        = string
  default     = "1h"
}

variable "portal_hostname" {
  description = "Hostname of the MCP portal this server is registered with (managed in homelab-automation, home-mcp.tf). Its servers-callback is allowed as an OAuth redirect."
  type        = string
  default     = "home-mcp.bruner.family"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?\\.${replace(var.zone_name, ".", "\\.")}$", var.portal_hostname))
    error_message = "portal_hostname must be a single label under zone_name."
  }
}

variable "mcp_server_id" {
  description = "Server ID in the MCP portal. Tools appear to clients as <id>_<tool>, so keep it short and without underscores."
  type        = string
  default     = "unas"

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.mcp_server_id))
    error_message = "mcp_server_id must be lowercase letters, digits and hyphens, with no underscores."
  }
}
