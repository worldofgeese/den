terraform {
  required_version = ">= 1.10.0"

  backend "s3" {
    bucket                      = "home-manager-tfstate"
    key                         = "fly-tuwunel/terraform.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://986a6235d3b664076ac2f12c986cba99.r2.cloudflarestorage.com" }
    use_path_style              = true
    use_lockfile                = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
  }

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
