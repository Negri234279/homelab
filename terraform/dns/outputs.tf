output "public_dns_records" {
  description = "Cloudflare CNAME records created for public apps"
  value = {
    for name, record in cloudflare_dns_record.public_app : name => {
      fqdn    = "${local.public_apps[name].subdomain}.${var.cloudflare_zone_name}"
      type    = "CNAME"
      target  = var.ddns_hostname
      proxied = true
    }
  }
}

output "local_dns_records" {
  description = "Pi-hole A records created for local apps"
  value = {
    for name, record in pihole_dns_record.local_app : name => {
      fqdn = "${local.local_apps[name].subdomain}.${var.cloudflare_zone_name}"
      type = "A"
      ip   = var.rpi5_ip
    }
  }
}

output "app_summary" {
  description = "Summary of all managed DNS records"
  value = {
    total_apps  = length(local.all_apps)
    public_apps = [for name, app in local.public_apps : "${app.subdomain}.${var.cloudflare_zone_name}"]
    local_apps  = [for name, app in local.local_apps : "${app.subdomain}.${var.cloudflare_zone_name}"]
  }
}
