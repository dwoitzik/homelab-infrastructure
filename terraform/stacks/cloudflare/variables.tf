variable "cloudflare_api_token" {
  type        = string
  description = "Cloudflare API token with Zone:DNS:Edit + Cloudflare Tunnel:Edit permissions"
  sensitive   = true
}

variable "zone_id" {
  type        = string
  description = "Cloudflare Zone ID for woitzik.dev"
  default     = "1f15ed0f3a8b497302ba339dcab3c060"
}

variable "account_id" {
  type        = string
  description = "Cloudflare Account ID"
  default     = "61863ddb47e05bc833c7671f69e3454c"
}

variable "tunnel_id" {
  type        = string
  description = "Cloudflare Tunnel ID (from cloudflared token)"
  default     = "1f2e0f78-214b-4f59-881d-37e22625ae6e"
}

variable "mc_playit_hostname" {
  type        = string
  description = "playit.gg tunnel hostname for mc.woitzik.dev CNAME."
  default     = "doing-sigma.gl.joinmc.link"
}

variable "mc_playit_port" {
  type        = number
  description = "Public port of the playit.gg tunnel, from playit's own SRV record (dig SRV _minecraft._tcp.<mc_playit_hostname>). Not the server's local 25565."
  default     = 35252
}
