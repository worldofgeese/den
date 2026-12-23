# DNS only: the Cloudflare Tunnel ingress config lives on loving-kypris and the
# obsolete Matrix ingress rule has already been removed, so no
# cloudflare_zero_trust_tunnel_cloudflared_config resource belongs here.

resource "cloudflare_dns_record" "matrix_a" {
  zone_id = var.cloudflare_zone_id
  name    = var.matrix_hostname
  type    = "A"
  content = fly_ip.shared_v4.address
  proxied = false
  ttl     = 1
  comment = var.cloudflare_record_comment
}

resource "cloudflare_dns_record" "matrix_aaaa" {
  zone_id = var.cloudflare_zone_id
  name    = var.matrix_hostname
  type    = "AAAA"
  content = fly_ip.public_v6.address
  proxied = false
  ttl     = 1
  comment = var.cloudflare_record_comment
}
