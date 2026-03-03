resource "pihole_dns_record" "local_app" {
  for_each = local.local_apps

  domain = "${each.value.subdomain}.${var.cloudflare_zone_name}"
  ip     = var.rpi5_ip
}
