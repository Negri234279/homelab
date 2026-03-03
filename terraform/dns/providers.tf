terraform {
  required_version = ">= 1.5.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
    pihole = {
      source  = "ryanwholey/pihole"
      version = "~> 0.0.12"
    }
  }
}

provider "cloudflare" {
  api_token = var.cloudflare_api_token
}

provider "pihole" {
  url       = var.pihole_url
  api_token = var.pihole_api_token
}
