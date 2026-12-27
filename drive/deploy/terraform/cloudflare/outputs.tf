output "mcp_url" {
  description = "Backend MCP endpoint. Claude connects through the home-mcp portal, not here."
  value       = "https://${var.hostname}/mcp"
}

output "tunnel_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.unifi_drive_mcp.id
}

output "tunnel_token" {
  description = "Token for `cloudflared tunnel run --token-file`. Store it in your secrets manager."
  value       = data.cloudflare_zero_trust_tunnel_cloudflared_token.unifi_drive_mcp.token
  sensitive   = true
}

output "access_aud" {
  description = "AUD tag of the backend Access app; cloudflared checks it."
  value       = cloudflare_zero_trust_access_application.unifi_drive_mcp.aud
}

output "access_team_domain" {
  description = "Access team domain."
  value       = local.team_domain
}

output "mcp_server_id" {
  description = "Server ID to list in the portal's servers (homelab-automation, clouds/cloudflare/mcp-portal)."
  value       = cloudflare_zero_trust_access_ai_controls_mcp_server.unas.id
}
