# Differences from upstream

This repository is a fork of [khuedoan/homelab](https://github.com/khuedoan/homelab).
The upstream documentation at <https://homelab.khuedoan.com> now describes
upstream's v0.1 **rewrite**, which this fork has **not** adopted. Use this table
to translate upstream instructions:

| Area | Upstream today (homelab.khuedoan.com) | This fork |
| --- | --- | --- |
| Base OS | NixOS | Fedora Server 44 |
| Provisioning | Nixie (PXE + NixOS installer) | Ansible + Docker Compose PXE server (dnsmasq, Kickstart) |
| Task runner | `just` (`just deploy`, `just user create ...`) | `make` and `scripts/` |
| Infra code | OpenTofu + Terragrunt units in `infra/` | Ansible in `metal/`, OpenTofu in `external/` |
| Terraform state | Cloudflare R2 | Terraform Cloud workspace `homelab-external` |
| Environments | `infra/production`, `infra/staging` | `metal/inventories/prod.yml` (staging inventory unused) |
| CNI / load balancer | Flannel + kube-vip | Cilium (kube-proxy replacement, L2 announcements) + kube-vip for the API |
| Ingress | Istio gateways, Gateway API `HTTPRoute`, ambient mTLS | ingress-nginx, `Ingress` objects |
| Exposing an app | Attach the `HTTPRoute` to the `public` Gateway | Ingress annotations `external-dns.alpha.kubernetes.io/target` + `cloudflare-proxied` |
| Identity | Kanidm only, clients provisioned automatically | Kanidm → **Dex** → apps; `scripts/hacks` creates the clients |
| Users | `just user create ENV NAME ...` | `./scripts/onboard-user NAME "Full Name" EMAIL` + `kanidm` CLI |
| Secrets | OpenBao + Bank-Vaults webhook | External Secrets Operator + `global-secrets` namespace + secret generator Job |
| Git server | Forgejo | Gitea |
| CI | Forgejo Actions | Woodpecker CI |
| Renovate | Forgejo Actions | Renovate GitHub app on GitHub |
| Backups | Velero to Backblaze B2, recovery mode | VolSync (restic) via `scripts/backup`, not scheduled by default |
| Databases | n/a | CloudNativePG (Gitea, Matrix) |
| Logging | Loki | Loki (single binary) + Grafana Alloy |
| Dashboard | Glance | Homepage |
| Apps | Immich, OpenCloud, Actual, ... | Actual Budget, Excalidraw, Jellyfin, Matrix, Ollama, PairDrop, Paperless, Speedtest |
| Docs | mdBook | MkDocs Material (`make docs`) |

Upstream content that still applies here, in spirit:

- The **prerequisites** (wired network, PXE and Wake-on-LAN in firmware, UEFI
  with Secure Boot off, static IPs, a VIP and a LoadBalancer range outside DHCP,
  a Cloudflare-managed domain).
- **PXE troubleshooting**: the controller's firewall must allow UDP 67/68 (DHCP),
  UDP 69 (TFTP), UDP 4011 (PXE proxy) and TCP 80 (boot files); turn off Wi-Fi on
  the controller; remove old OS boot entries if a machine boots its previous OS.
- **VPN setup**: Tailscale as a subnet router, WireGuard with port forwarding.
- **Using GitHub and the self-hosted Git server together** (two push URLs).
- The **add or remove nodes** procedure (drain, delete the node, power off, remove
  it from the inventory, re-run), with the inventory being
  `metal/inventories/prod.yml` instead of `hosts.json`.
- **Single-node adjustments**: here, set Ceph pool sizes to 1 in `system/rook-ceph/values.yaml`
  and remove the control-plane taint.
- The **Diátaxis** layout of the documentation: tutorials, concepts, how-to guides, reference.
