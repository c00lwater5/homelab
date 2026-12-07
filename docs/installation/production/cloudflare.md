# Cloudflare setup

Cloudflare provides three things to the homelab:

| Feature | Used by | Purpose |
| --- | --- | --- |
| DNS for `mukhtaar.org` | external-dns | A record for every Ingress, created automatically |
| DNS-01 challenge | cert-manager | Trusted Let's Encrypt certificates, even for hosts that are only reachable on the LAN |
| Cloudflare Tunnel | cloudflared | Publishes selected apps on the internet without opening any port on the router |

Everything on the Cloudflare side is created by OpenTofu in `external/`. You
only create the account, the zone and one API token by hand.

## How it fits together

```mermaid
flowchart LR
  subgraph cf[Cloudflare]
    dns[DNS zone mukhtaar.org]
    tunnel[Tunnel 'homelab']
  end
  subgraph k8s[Cluster]
    edns[external-dns]
    cm[cert-manager]
    cfd[cloudflared]
    nginx[ingress-nginx<br/>192.168.0.225]
  end
  internet((Internet)) --> dns
  dns -- proxied CNAME --> tunnel
  cfd -- outbound connection --> tunnel
  cfd --> nginx
  edns -- API token --> dns
  cm -- API token, TXT records --> dns
  lan((LAN / VPN)) -- A record 192.168.0.225 --> nginx
```

- **Private apps** (most of them): external-dns creates an unproxied **A record**
  pointing at ingress-nginx's LAN address `192.168.0.225`. The name resolves
  everywhere, but the address is only reachable from the LAN or over the VPN.
- **Public apps** (`draw`, `chat`): the Ingress also carries the tunnel
  annotations, so external-dns creates a **proxied CNAME** to
  `homelab-tunnel.mukhtaar.org`. Cloudflare receives the request and sends it down the
  tunnel, and cloudflared forwards it to ingress-nginx.
- **Certificates**: every Ingress has `cert-manager.io/cluster-issuer: letsencrypt-prod`.
  cert-manager proves domain ownership by creating a `_acme-challenge` TXT record
  through the API, so no inbound access is needed.

## What OpenTofu creates

`external/modules/cloudflare/main.tf`:

| Resource | Details |
| --- | --- |
| `cloudflare_zero_trust_tunnel_cloudflared.homelab` | A tunnel named `homelab`, locally configured (`config_src = "local"`), with a random 64-character secret |
| `cloudflare_dns_record.tunnel` | `homelab-tunnel.mukhtaar.org` CNAME → `<tunnel-id>.cfargotunnel.com`, **not** proxied: it only exists as a target for the CNAMEs external-dns creates |
| `cloudflare_api_token.external_dns` | Token `homelab_external_dns` with Zone Read and DNS Write on the zone |
| `cloudflare_api_token.cert_manager` | Token `homelab_cert_manager` with the same permissions |
| Secret `cloudflared/cloudflared-credentials` | `credentials.json` for cloudflared (account, tunnel ID and secret) |
| Secret `external-dns/cloudflare-api-token` | Key `value`, read by external-dns as `CF_API_TOKEN` |
| Secret `cert-manager/cloudflare-api-token` | Key `api-token`, read by the `letsencrypt-prod` ClusterIssuer |

Each component gets its own narrowly-scoped token, and the token you create by
hand never enters the cluster.

## Step by step

### 1. Domain and zone

1. Create a Cloudflare account and add your domain as a zone (move the
   nameservers at your registrar, or register the domain with Cloudflare).
2. Under **SSL/TLS**, use **Full** mode: cloudflared talks HTTPS to ingress-nginx.
3. Copy your **Account ID** (zone Overview page, right column).

### 2. API token for OpenTofu

Create a token under **My Profile → API Tokens → Create Token → Custom token**
with at least:

- Account → **Cloudflare Tunnel**: Edit (create the tunnel)
- User → **API Tokens**: Edit (create the external-dns and cert-manager tokens)
- Zone → **Zone**: Read, and Zone → **DNS**: Edit, for your zone (the tunnel CNAME and permission lookups)

### 3. Terraform Cloud workspace

State lives in Terraform Cloud (`external/versions.tf`): organisation
`mukhtaar_org`, workspace `homelab-external`. Create the workspace and set
**Execution Mode** to **Local**, so plans run on your workstation, which can
reach the cluster. Log in once with `tofu login app.terraform.io`. The token is
saved in `~/.terraform.d/credentials.tfrc.json`.

### 4. Variables

```sh
cd external
cp terraform.tfvars.example terraform.tfvars   # git-ignored
```

Fill in `cloudflare_account_id`, `cloudflare_api_token`, the `ntfy` URL and topic,
and any `extra_secrets` (WireGuard private key, Tailscale auth key, restic
credentials). The domain is hard-coded in `modules/cloudflare/main.tf`
(`mukhtaar.org`) and in the cloudflared config (`system/cloudflared/values.yaml`).

### 5. Apply

From the repository root, inside `nix develop`:

```sh
export KUBE_CONFIG_PATH=$PWD/metal/kubeconfig.yaml
make -C external plan     # review
make -C external          # creates namespaces, then tofu apply
```

The cluster must already be running: OpenTofu writes Kubernetes Secrets.
Before changing provider versions or moving resources, back up the state
(`tofu state pull > ~/.local/state/homelab-tfstate/<date>.tfstate`, mode 600).

## Publishing an app on the internet

Add two annotations to the app's Ingress, next to the certificate one:

```yaml
ingress:
  main:
    annotations:
      cert-manager.io/cluster-issuer: letsencrypt-prod
      external-dns.alpha.kubernetes.io/target: homelab-tunnel.mukhtaar.org
      external-dns.alpha.kubernetes.io/cloudflare-proxied: "true"
```

Commit, push, sync. external-dns replaces the A record with a proxied CNAME
within ~5 minutes (`interval: 5m`, also triggered on changes). cloudflared
already accepts `*.mukhtaar.org`, so no tunnel change is needed. Anything public
should have its own login, or sit behind
[Cloudflare Access](https://developers.cloudflare.com/cloudflare-one/applications/).

To make an app private again, remove the two annotations. external-dns runs with
`policy: upsert-only`, so it **won't delete** the old CNAME by itself. Delete
the record in the Cloudflare dashboard, and external-dns then creates the A record.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Name doesn't resolve | `kubectl -n external-dns logs deploy/external-dns`; the Ingress needs an address (`kubectl get ingress -A`) |
| Certificate stays `False` | `kubectl get certificate,challenge -A`; `kubectl -n cert-manager logs deploy/cert-manager` (token expired or missing permission) |
| Public app returns 404/502 | `kubectl -n cloudflared logs deploy/cloudflared`; the tunnel shows *Healthy* in Zero Trust → Networks → Tunnels |
| Token rotation | `tofu apply -replace=module.cloudflare.cloudflare_api_token.external_dns` (same for `cert_manager`), then restart the consumer |

## Without Cloudflare

- DNS: point cert-manager and external-dns at another supported provider, or
  see [Alternate DNS setup](../../how-to-guides/alternate-dns-setup.md) and `scripts/get-dns-config`.
- Tunnel: use the VPN (WireGuard/Tailscale), router port forwarding, or a small
  VPS with WireGuard.
