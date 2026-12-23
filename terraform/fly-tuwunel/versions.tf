terraform {
  required_version = ">= 1.5.0"

  required_providers {
    fly = {
      source  = "ampbase-io/fly"
      version = "~> 0.3.8"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
  }
}

# Credentials come from the environment (never from tfvars/state):
#   FLY_API_TOKEN       — ~/.fly/bin/fly auth token (or an org token from
#                         `fly tokens create org personal`)
#   CLOUDFLARE_API_KEY  — gopass tokens/cloudflare/api-key (legacy Global API Key)
#   CLOUDFLARE_EMAIL    — cloudflare@tao.mozmail.com (matches the Global API Key)
#
# The Cloudflare credential available here is a Global API Key, not a scoped
# API token, so the provider is authenticated with CLOUDFLARE_API_KEY +
# CLOUDFLARE_EMAIL instead of CLOUDFLARE_API_TOKEN.
provider "fly" {
  org_slug = var.fly_org_slug
}

provider "cloudflare" {}
