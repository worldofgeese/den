terraform {
  required_version = ">= 1.10.0"

  backend "s3" {
    bucket                      = "home-manager-tfstate"
    key                         = "oracle/terraform.tfstate"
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
    oci = {
      source  = "oracle/oci"
      version = "~> 10.0"
    }
  }
}

provider "oci" {
  tenancy_ocid     = var.tenancy_ocid
  user_ocid        = var.user_ocid
  fingerprint      = var.fingerprint
  private_key_path = var.private_key_path
  region           = var.region
}
