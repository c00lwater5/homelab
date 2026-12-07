data "cloudflare_zone" "zone" {
  filter = {
    name = "mukhtaar.org"
  }
}

data "cloudflare_api_token_permission_groups_list" "all" {}

locals {
  # Names repeat across scopes (account, zone, ...), so only look at
  # zone-level groups, like v4's permission_groups.all.zone[...] did
  zone_permission_group_ids = {
    for group in data.cloudflare_api_token_permission_groups_list.all.result :
    group.name => group.id...
    if contains(group.scopes, "com.cloudflare.api.account.zone")
  }
  permission_group_ids = {
    for name in ["Zone Read", "DNS Write"] : name => one(distinct(local.zone_permission_group_ids[name]))
  }

  # Zone-level permissions shared by the external-dns and cert-manager tokens
  dns_token_policies = [{
    effect = "allow"
    # Same order as the tokens hold them, so the policy shows no diff
    permission_groups = [
      { id = local.permission_group_ids["DNS Write"] },
      { id = local.permission_group_ids["Zone Read"] },
    ]
    resources = jsonencode({
      "com.cloudflare.api.account.zone.*" = "*"
    })
  }]
}

resource "random_password" "tunnel_secret" {
  length  = 64
  special = false
}

# v4 cloudflare_tunnel; cloudflared runs it from the local credentials.json
resource "cloudflare_zero_trust_tunnel_cloudflared" "homelab" {
  account_id    = var.cloudflare_account_id
  name          = "homelab"
  config_src    = "local"
  tunnel_secret = base64encode(random_password.tunnel_secret.result)
}

moved {
  from = cloudflare_tunnel.homelab
  to   = cloudflare_zero_trust_tunnel_cloudflared.homelab
}

# Not proxied, not accessible. Just a record for auto-created CNAMEs by external-dns.
resource "cloudflare_dns_record" "tunnel" {
  zone_id = data.cloudflare_zone.zone.id
  type    = "CNAME"
  # v5 wants the full name; a short one shows a diff on every plan
  name    = "homelab-tunnel.mukhtaar.org"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.homelab.id}.cfargotunnel.com"
  proxied = false
  ttl     = 1 # Auto
}

moved {
  from = cloudflare_record.tunnel
  to   = cloudflare_dns_record.tunnel
}

resource "kubernetes_secret_v1" "cloudflared_credentials" {
  metadata {
    name      = "cloudflared-credentials"
    namespace = "cloudflared"

    annotations = {
      "app.kubernetes.io/managed-by" = "Terraform"
    }
  }

  data = {
    "credentials.json" = jsonencode({
      AccountTag   = var.cloudflare_account_id
      TunnelName   = cloudflare_zero_trust_tunnel_cloudflared.homelab.name
      TunnelID     = cloudflare_zero_trust_tunnel_cloudflared.homelab.id
      TunnelSecret = base64encode(random_password.tunnel_secret.result)
    })
  }
}

resource "cloudflare_api_token" "external_dns" {
  name     = "homelab_external_dns"
  policies = local.dns_token_policies
}

resource "kubernetes_secret_v1" "external_dns_token" {
  metadata {
    name      = "cloudflare-api-token"
    namespace = "external-dns"

    annotations = {
      "app.kubernetes.io/managed-by" = "Terraform"
    }
  }

  data = {
    "value" = cloudflare_api_token.external_dns.value
  }
}

resource "cloudflare_api_token" "cert_manager" {
  name     = "homelab_cert_manager"
  policies = local.dns_token_policies
}

resource "kubernetes_secret_v1" "cert_manager_token" {
  metadata {
    name      = "cloudflare-api-token"
    namespace = "cert-manager"

    annotations = {
      "app.kubernetes.io/managed-by" = "Terraform"
    }
  }

  data = {
    "api-token" = cloudflare_api_token.cert_manager.value
  }
}
