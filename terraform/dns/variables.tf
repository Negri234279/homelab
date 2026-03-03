variable "cloudflare_api_token" {
  description = "Cloudflare API token with DNS edit permissions"
  type        = string
  sensitive   = true
}

variable "cloudflare_zone_name" {
  description = "Cloudflare DNS zone name"
  type        = string
  default     = "negri.es"
}

variable "pihole_url" {
  description = "Pi-hole admin URL"
  type        = string
  default     = "http://192.168.1.7"
}

variable "pihole_api_token" {
  description = "Pi-hole API token for DNS management"
  type        = string
  sensitive   = true
}

variable "rpi5_ip" {
  description = "IP address of the RPi5 running k3s"
  type        = string
  default     = "192.168.1.7"
}

variable "ddns_hostname" {
  description = "DDNS hostname that public CNAMEs point to (not managed by Terraform)"
  type        = string
  default     = "ddns.negri.es"
}

variable "apps_config_path" {
  description = "Relative path to the kubernetes/apps directory containing app-config.yml files"
  type        = string
  default     = "../../kubernetes/apps"
}
