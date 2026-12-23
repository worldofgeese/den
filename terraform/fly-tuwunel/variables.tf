variable "fly_org_slug" {
  description = "Fly.io organization slug owning the app"
  type        = string
  default     = "personal"
}

variable "fly_app_org" {
  description = "Fly.io organization slug stored on the app (the API returns \"tao-hansen\" for the personal org, which flyctl displays as slug \"personal\")"
  type        = string
  default     = "tao-hansen"
}

variable "fly_region" {
  description = "Fly.io region for the app's machine and volume"
  type        = string
  default     = "fra"
}

variable "fly_app_name" {
  description = "Fly.io app name"
  type        = string
  default     = "swans-matrix"
}

variable "fly_volume_name" {
  description = "Fly.io volume name mounted by the Tuwunel machine"
  type        = string
  default     = "tuwunel_data"
}

variable "fly_volume_size_gb" {
  description = "Fly.io volume size in GB"
  type        = number
  default     = 3
}

variable "fly_machine_name" {
  description = "Fly.io machine name (must match the existing machine on import)"
  type        = string
  default     = "lustrous-feather-1225"
}

variable "fly_machine_image" {
  description = "Container image for the Tuwunel machine"
  type        = string
  default     = "ghcr.io/matrix-construct/tuwunel:latest"
}

variable "matrix_hostname" {
  description = "Public Matrix hostname served by Fly.io and Cloudflare DNS"
  type        = string
  default     = "matrix.swans.quest"
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone ID for swans.quest"
  type        = string
}

variable "cloudflare_record_comment" {
  description = "Comment applied to the Cloudflare A/AAAA records"
  type        = string
  default     = "Matrix homeserver on Fly.io (swans-matrix)"
}

variable "tuwunel_registration_token" {
  description = "Registration token for Tuwunel (stored in gopass at services/matrix/swans-quest/registration-token; never commit it)"
  type        = string
  sensitive   = true
}
