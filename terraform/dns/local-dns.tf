locals {
  # Servicios de infraestructura con DNS local fijo (no provienen de app-config.yml)
  infra_services = {
    pihole  = "pihole"
    traefik = "traefik"
  }
}

resource "pihole_dns_record" "infra_service" {
  for_each = local.infra_services

  domain = "${each.value}.${var.cloudflare_zone_name}"
  ip     = var.rpi5_ip
}

resource "pihole_dns_record" "local_app" {
  for_each = local.local_apps

  domain = "${each.value.subdomain}.${var.cloudflare_zone_name}"
  ip     = var.rpi5_ip
}
