resource "cloudflare_dns_record" "public_app" {
  for_each = local.public_apps

  zone_id = data.cloudflare_zones.domain.result[0].id
  name    = each.value.subdomain
  type    = "CNAME"
  content = var.ddns_hostname
  proxied = true
  ttl     = 1 # Auto TTL when proxied
}
