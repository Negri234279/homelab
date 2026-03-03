locals {
  # Discover all app-config.yml files under kubernetes/apps/*/
  app_config_files = fileset(var.apps_config_path, "*/app-config.yml")

  # Parse each config file into a map keyed by app name
  all_apps = {
    for f in local.app_config_files :
    yamldecode(file("${var.apps_config_path}/${f}")).name => yamldecode(file("${var.apps_config_path}/${f}"))
  }

  # Partition apps by access type
  public_apps = {
    for name, app in local.all_apps : name => app if app.access == "public"
  }

  local_apps = {
    for name, app in local.all_apps : name => app if app.access == "local"
  }
}

data "cloudflare_zones" "domain" {
  filter = {
    name = var.cloudflare_zone_name
  }
}
