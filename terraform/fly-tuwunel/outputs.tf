output "fly_app_name" {
  description = "Fly.io app name"
  value       = fly_app.tuwunel.name
}

output "fly_machine_id" {
  description = "Fly.io machine ID"
  value       = fly_machine.tuwunel.id
}

output "fly_volume_id" {
  description = "Fly.io volume ID"
  value       = fly_volume.tuwunel_data.id
}

output "fly_ipv4" {
  description = "Shared IPv4 address assigned to the app"
  value       = fly_ip.shared_v4.address
}

output "fly_ipv6" {
  description = "Dedicated IPv6 address assigned to the app"
  value       = fly_ip.public_v6.address
}

output "matrix_url" {
  description = "Public Matrix homeserver URL"
  value       = "https://${var.matrix_hostname}"
}
