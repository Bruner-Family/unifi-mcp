terraform {
  required_version = ">= 1.9.0" # cross-variable validation in variables.tf

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Partial configuration: bucket and prefix come from -backend-config so
  # nothing environment-specific is committed. CI passes them from the
  # TF_STATE_BUCKET variable; locally:
  #   terraform init -backend-config="bucket=<bucket>" -backend-config="prefix=terraform/unifi-drive-mcp"
  backend "gcs" {}
}

# Reads CLOUDFLARE_API_TOKEN from the environment. The token needs:
#   Account: Cloudflare Tunnel Edit, Access: Apps and Policies Edit, MCP Portals Edit
#   Zone:    DNS Edit
provider "cloudflare" {}
