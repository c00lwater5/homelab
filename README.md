# Homelab

**[Overview](#overview) • [Services](#services) • [Repository structure](#repository-structure) • [Get started](#get-started) • [Users](#users-and-sign-in) • [Your own projects](#deploying-your-own-projects) • [Documentation](#documentation)**

This repository uses [Infrastructure as Code](https://en.wikipedia.org/wiki/Infrastructure_as_code)
and [GitOps](https://opengitops.dev) to provision, operate and update the
self-hosted services in my homelab at `mukhtaar.org`.
Git is the source of truth: a push to `master` is what changes the cluster.

It is a fork of [khuedoan/homelab](https://github.com/khuedoan/homelab) (documented at
<https://homelab.khuedoan.com>), kept on the original Fedora / Ansible / Gitea / NGINX
design. Upstream has since moved to NixOS, Istio, Forgejo and OpenBao; see
[Differences from upstream](docs/reference/upstream-differences.md) before following
upstream instructions.

> **What is a homelab?**
>
> A laboratory at home where you can self-host, experiment with new technologies,
> practise for certifications, and so on. See the
> [r/homelab introduction](https://www.reddit.com/r/homelab/wiki/introduction) and the
> [Home Operations Discord community](https://discord.gg/home-operations).

## Overview

Project status: **ALPHA**. This is a personal lab, not a production platform;
expect breaking changes.

### Hardware

The cluster runs on two VirtualBox 7.2 virtual machines on a single Windows host,
plus a workstation VM (`DEVELOPMENT`) that runs the tooling. How to create them:
[VirtualBox setup](docs/installation/production/virtualbox.md).

| Machine | Role | IP | MAC | CPU / RAM / Disk |
| :-- | :-- | :-- | :-- | :-- |
| `NODE01` | k3s control plane (tainted `NoSchedule`), Ceph mons, OSD, mgr, Prometheus | `192.168.0.5` | `08:00:27:c0:96:6f` | 6 vCPU / 8000 MB + 7.5 GiB zram / 150 GB, EFI |
| `NODE02` | k3s worker, the only node for ordinary workloads | `192.168.0.6` | `08:00:27:64:b6:f9` | 6 vCPU / 8000 MB + 7.5 GiB zram / 150 GB, EFI |
| `DEVELOPMENT` (workstation) | Ansible, OpenTofu, `kubectl`, ephemeral PXE server | `192.168.0.4` | `08:00:27:29:b0:38` | 8 vCPU / 4500 MB / 40 GB, BIOS |

- Nodes: Fedora Server 44, UEFI firmware booting the network first (so empty disks install themselves over PXE;
  stop the PXE server afterwards, or a rebooting node reinstalls), one bridged `virtio-net` adapter (`enp0s3`)
  on the host's Intel I226-V, SATA (AHCI) disk `sda`.
- Workstation: Linux Mint 22.3 with Docker. The PXE server (dnsmasq for DHCP proxy/TFTP plus an HTTP server) runs here only while provisioning.
- Kubernetes API VIP (kube-vip): `192.168.0.100`
- LoadBalancer IP pool (Cilium): `192.168.0.224/27`. `.224` is WireGuard, `.225` is ingress-nginx (all web apps).
- A third node, `node03`, was removed because the host didn't have enough RAM.

More: [Infrastructure](docs/reference/architecture/infrastructure.md) · [Networking](docs/reference/architecture/networking.md)

### Features

- [x] Automated bare metal provisioning with PXE boot (Fedora Kickstart)
- [x] Automated Kubernetes installation and management (k3s, kube-vip, Cilium)
- [x] Installing and managing applications using GitOps (Argo CD ApplicationSet)
- [x] Automatic OS updates and rolling reboots (dnf-automatic + kured)
- [x] Dependency update pull requests (Renovate)
- [x] Modular architecture: add a folder to deploy an app, delete it to remove it
- [x] Automated certificates (cert-manager, Let's Encrypt DNS-01)
- [x] Automatic DNS records for every Ingress (external-dns + Cloudflare)
- [x] Expose services to the internet securely with [Cloudflare Tunnel](https://www.cloudflare.com/products/tunnel/)
- [x] VPN (WireGuard or Tailscale)
- [x] Single sign-on (Kanidm + Dex)
- [x] Git server, CI/CD and private container registry (Gitea, Woodpecker, Zot)
- [x] Distributed storage (Rook Ceph)
- [x] Managed PostgreSQL (CloudNativePG)
- [x] Monitoring, alerting and logging (Prometheus, Grafana, Loki, Alloy, ntfy)
- [x] Backup and restore of volumes (VolSync, restic), manual for now
- [x] Infrastructure testing (Go tests)

### Services

All under `mukhtaar.org`. Unless marked public, a hostname resolves to the LAN
address `192.168.0.225` and works only at home or over the VPN.

| Service | URL | Sign-in |
| :-- | :-- | :-- |
| Homepage dashboard | `home.mukhtaar.org` | |
| Argo CD | `argocd.mukhtaar.org` | `admin` (break-glass) |
| Gitea | `git.mukhtaar.org` | SSO (Dex) |
| Woodpecker CI | `ci.mukhtaar.org` | through Gitea |
| Zot registry | `registry.mukhtaar.org` | none yet |
| Grafana | `grafana.mukhtaar.org` | SSO (Dex), `editor` = Admin |
| Kanidm (identity) | `auth.mukhtaar.org` | users' own credentials |
| Dex (OIDC broker) | `dex.mukhtaar.org` | |
| Matrix (Dendrite) / Element | `matrix.mukhtaar.org` / `chat.mukhtaar.org` (**public**) | Matrix accounts |
| Excalidraw | `draw.mukhtaar.org` (**public**) | |
| Actual Budget | `budget.mukhtaar.org` | server password |
| Jellyfin | `jellyfin.mukhtaar.org` | local accounts |
| Paperless-ngx | `paperless.mukhtaar.org` | local accounts |
| Ollama | `ollama.mukhtaar.org` | |
| PairDrop | `drop.mukhtaar.org` | |
| OpenSpeedTest | `speedtest.mukhtaar.org` | |

Some apps (Jellyfin, Ollama, Paperless, Speedtest) may be scaled to 0 when
node02 is short of memory.

### Tech stack

| Name | Used for |
| :-- | :-- |
| [Ansible](https://www.ansible.com) | Bare metal provisioning and configuration (`metal/`) |
| [Argo CD](https://argoproj.github.io/cd) | GitOps: deploys `system/`, `platform/` and `apps/` from Git |
| [cert-manager](https://cert-manager.io) | Let's Encrypt certificates via Cloudflare DNS-01 |
| [Cilium](https://cilium.io) | eBPF CNI, kube-proxy replacement, LoadBalancer IPs, Hubble |
| [Cloudflare](https://www.cloudflare.com) | DNS and Tunnel |
| [CloudNativePG](https://cloudnative-pg.io) | PostgreSQL for Gitea and Matrix |
| [Dex](https://dexidp.io) | OIDC broker between apps and Kanidm |
| [Docker](https://www.docker.com) | Ephemeral PXE server |
| [ExternalDNS](https://github.com/kubernetes-sigs/external-dns) | Syncs Ingress hostnames to Cloudflare |
| [External Secrets](https://external-secrets.io) | Distributes generated secrets to app namespaces |
| [Fedora Server](https://fedoraproject.org/server/) | Node operating system |
| [Gitea](https://about.gitea.com) | Self-hosted Git; the repo Argo CD reads from |
| [Grafana](https://grafana.com) + [Loki](https://grafana.com/oss/loki) + [Alloy](https://grafana.com/oss/alloy) | Dashboards, logs and log collection |
| [Helm](https://helm.sh) | Every component is an umbrella Helm chart |
| [K3s](https://k3s.io) + [kube-vip](https://kube-vip.io) | Lightweight Kubernetes with a highly available API address |
| [Kanidm](https://kanidm.com) | Identity management (users, groups, passkeys) |
| [kured](https://kured.dev) | Reboots nodes after OS updates |
| [NGINX Ingress](https://kubernetes.github.io/ingress-nginx/) | HTTP(S) routing for all apps |
| [Nix](https://nixos.org) | Reproducible development shell |
| [ntfy](https://ntfy.sh) | Alert notifications to phone and desktop |
| [OpenTofu](https://opentofu.org) | Cloudflare and secret resources (`external/`) |
| [Prometheus](https://prometheus.io) | Metrics and alerting |
| [Renovate](https://docs.renovatebot.com) | Dependency update pull requests |
| [Rook Ceph](https://rook.io) | Replicated block and file storage |
| [Tailscale](https://tailscale.com) / [WireGuard](https://www.wireguard.com) | Remote access |
| [VolSync](https://volsync.readthedocs.io) | Volume backups with restic |
| [Woodpecker CI](https://woodpecker-ci.org) | CI pipelines |
| [Zot](https://zotregistry.dev) | Private container registry |

## How it works

```mermaid
flowchart LR
  dev[git push] --> github[GitHub master]
  github -- pull mirror, every 10 min --> gitea[Gitea ops/homelab]
  gitea --> argocd[Argo CD]
  argocd -- auto-sync, prune, self-heal --> cluster[Cluster]
  renovate[Renovate] -- pull requests --> github
```

- **Layers**: `metal` (machines, OS, Kubernetes) → `system` (cluster infrastructure) →
  `platform` (Git, CI, SSO, dashboards) → `apps`, with `external` (Cloudflare) on the side.
- **Discovery**: an Argo CD ApplicationSet turns every folder in `system/*`, `platform/*`
  and `apps/*` into an Application whose name and namespace are the folder's name.
  Adding a folder deploys an app, and deleting it removes the app **and its data**.
- **Mirror**: Argo CD reads from the in-cluster Gitea, which mirrors GitHub every 10
  minutes (**Synchronize Now** in the mirror's settings forces it).
- **Ingress**: every web app is an Ingress on ingress-nginx. external-dns publishes its
  name and cert-manager gets its certificate. Two annotations publish it through the
  Cloudflare Tunnel.

## Repository structure

```
.
├── metal/      Ansible: PXE-install Fedora, k3s, kube-vip, Cilium, auto-upgrades
├── system/     Argo CD, Rook Ceph, ingress-nginx, cert-manager, external-dns,
│               cloudflared, monitoring, Loki + Alloy, CloudNativePG, kured, VolSync
├── platform/   Gitea, Woodpecker, Zot, Kanidm, Dex, Grafana, External Secrets,
│               global-secrets (secret generator)
├── apps/       User applications (one umbrella Helm chart per folder)
├── external/   OpenTofu: Cloudflare tunnel, DNS record, API tokens, ntfy, extra secrets
├── scripts/    Admin helpers (onboard-user, argocd-admin-password, hacks, ...)
├── test/       Go smoke/integration tests and benchmarks
├── docs/       This documentation (MkDocs: `make docs`)
├── .woodpecker/ CI pipelines (pre-commit, helm diff on pull requests)
├── flake.nix   Development shell (`nix develop`)
└── Makefile    `make` = metal + system + external + smoke test + post-install
```

Each folder under `system/`, `platform/` and `apps/` holds a `Chart.yaml` (the
upstream chart as a dependency), a `values.yaml`, and optional `templates/`
(ExternalSecrets, databases, monitors). The folder-by-folder reference is in
[Repository structure](docs/reference/repository-structure.md).

## Get started

1. **Prerequisites**: machines with PXE and Wake-on-LAN enabled (UEFI, Secure Boot off),
   a wired LAN, static IPs, a free range for the VIP and LoadBalancer IPs, and a domain on
   Cloudflare. See [Prerequisites](docs/installation/production/prerequisites.md).
2. **External resources**: a Terraform Cloud workspace (`homelab-external`, local
   execution), a Cloudflare API token and an ntfy topic.
   See [External resources](docs/installation/production/external-resources.md) and
   [Cloudflare setup](docs/installation/production/cloudflare.md).
3. **Configure**: `nix develop`, then `make configure` (domain, seed repo, timezone, IP range)
   and edit `metal/inventories/prod.yml` (IP, MAC, disk and interface per node).
   See [Configuration](docs/installation/production/configuration.md).
4. **Deploy**: `make`. This runs `make metal` (PXE + Fedora + k3s + Cilium), `make system`
   (Argo CD bootstrap), `make external` (OpenTofu), the smoke test and `make post-install`
   (`scripts/hacks`). See [Deployment](docs/installation/production/deployment.md).
5. **Post-installation**: back up `~/.ssh/id_ed25519*`, `metal/kubeconfig.yaml`,
   `~/.terraform.d/credentials.tfrc.json` and `external/terraform.tfvars`; collect admin
   passwords; create users. See [Post-installation](docs/installation/post-installation.md).

To try it without hardware, see the [Sandbox](docs/installation/sandbox.md) (k3d).

Everyday commands (inside `nix develop`, from the repository root):

```sh
export KUBECONFIG=$PWD/metal/kubeconfig.yaml
./scripts/get-status                 # Argo CD apps and ingresses
./scripts/argocd-admin-password      # Argo CD admin password
make -C external plan                # Cloudflare / secrets changes (needs KUBE_CONFIG_PATH)
make test                            # Go tests
make docs                            # preview the docs at http://localhost:8000
```

## Cloudflare and external resources

| Provider | Resource | Purpose |
| :-- | :-- | :-- |
| Terraform Cloud | Workspace `homelab-external` | OpenTofu state for `external/` |
| Cloudflare | DNS zone `mukhtaar.org` | Records for every Ingress, DNS-01 for certificates |
| Cloudflare | Tunnel `homelab` | Publishes chosen apps without opening router ports |
| ntfy | Topic | Alert notifications |

OpenTofu creates the tunnel and the `homelab-tunnel.mukhtaar.org` CNAME, plus a scoped
API token each for external-dns and cert-manager, and writes the Kubernetes Secrets
they need. Private apps get an A record to `192.168.0.225`; public ones get a
proxied CNAME to the tunnel. Full walkthrough: [Cloudflare setup](docs/installation/production/cloudflare.md).

## Users and sign-in

Kanidm (`auth.mukhtaar.org`) holds the users; Dex connects Grafana and Gitea to it,
and Woodpecker signs in through Gitea. Only members of the Kanidm `editor` group can
sign in through SSO. To add someone:

```sh
kanidm login --url https://auth.mukhtaar.org --name idm_admin
./scripts/onboard-user johndoe "John Doe" johndoe@example.com
```

This creates the person, adds them to `editor`, and prints a one-time link where they
set a passkey or a 10+ character password with TOTP (and click **Save changes**).
Matrix, Jellyfin, Paperless and Actual Budget have their own accounts.
The full guide, covering groups, removing users and adding SSO apps, is
[User onboarding](docs/getting-started/user-onboarding.md).

## Deploying your own projects

Push the project to Gitea, enable it in Woodpecker, let a pipeline build and push
the image to `registry.mukhtaar.org`, then describe the deployment in this repo with
`./scripts/new-service myapp` (an app-template chart with an Ingress at
`myapp.mukhtaar.org`). Argo CD deploys it, and DNS and TLS follow automatically.
Secrets come from the secret generator and External Secrets, and databases from
CloudNativePG. Step by step: [Develop and deploy your own projects](docs/how-to-guides/deploy-your-own-projects.md).

## Operating the cluster

Key rules for this two-node cluster:

- node02 is the only worker, so **don't drain it**. Reboot with Ceph `noout` set instead.
- Removing a chart or app from Git **deletes its volumes** (Argo CD prunes PVCs; reclaim policy `Delete`). Back up first.
- k3s, Cilium and kube-vip are applied by Ansible, not Argo CD.
- Ceph monitors live on the nodes' root disks: prune unused images if `MON_DISK_LOW` appears.

The runbook covers health checks, reboots, shutdown, upgrades, databases, logs and
Terraform: [Operations](docs/how-to-guides/operations.md).

## Documentation

The `docs/` folder is a MkDocs site (`make docs`; start at the [docs home page](docs/index.md)). It follows [Diátaxis](https://diataxis.fr):

- **Installation**: [Sandbox](docs/installation/sandbox.md), [Prerequisites](docs/installation/production/prerequisites.md), [VirtualBox setup](docs/installation/production/virtualbox.md), [External resources](docs/installation/production/external-resources.md), [Cloudflare setup](docs/installation/production/cloudflare.md), [Configuration](docs/installation/production/configuration.md), [Deployment](docs/installation/production/deployment.md), [Post-installation](docs/installation/post-installation.md)
- **Getting started**: [VPN setup](docs/getting-started/vpn-setup.md), [User onboarding](docs/getting-started/user-onboarding.md), [Pre-commit hooks](docs/getting-started/install-pre-commit-hooks.md)
- **Concepts**: [PXE boot](docs/concepts/pxe-boot.md), [Secrets management](docs/concepts/secrets-management.md), [Certificate management](docs/concepts/certificate-management.md), [Development shell](docs/concepts/development-shell.md), [Testing](docs/concepts/testing.md)
- **How-to guides**: [Operations](docs/how-to-guides/operations.md), [Deploy your own projects](docs/how-to-guides/deploy-your-own-projects.md), [Expose services to the internet](docs/how-to-guides/expose-services-to-the-internet.md), [Backup and restore](docs/how-to-guides/backup-and-restore.md), [Add or remove nodes](docs/how-to-guides/add-or-remove-nodes.md), [Cluster shutdown and startup](docs/how-to-guides/cluster-shutdown-and-startup.md), [Use both GitHub and Gitea](docs/how-to-guides/use-both-github-and-gitea.md), [Run commands on multiple nodes](docs/how-to-guides/run-commands-on-multiple-nodes.md), [Alternate DNS setup](docs/how-to-guides/alternate-dns-setup.md), [Single node cluster adjustments](docs/how-to-guides/single-node-cluster-adjustments.md), [Disable DHCP proxy in dnsmasq](docs/how-to-guides/disable-dhcp-proxy-in-dnsmasq.md), [Media management](docs/how-to-guides/media-management.md), [Updating documentation](docs/how-to-guides/updating-documentation.md)
- **Troubleshooting**: [PXE boot](docs/how-to-guides/troubleshooting/pxe-boot.md)
- **Reference**: [Repository structure](docs/reference/repository-structure.md), [Architecture overview](docs/reference/architecture/overview.md), [Infrastructure](docs/reference/architecture/infrastructure.md), [Networking](docs/reference/architecture/networking.md), [Decision records](docs/reference/architecture/decision-records.md), [Differences from upstream](docs/reference/upstream-differences.md), [FAQ](docs/reference/faq.md), [Roadmap](docs/reference/roadmap.md), [Changelog](docs/reference/changelog.md), [Contributing](docs/reference/contributing.md), [License](docs/reference/license.md)

## License

Based on [khuedoan/homelab](https://github.com/khuedoan/homelab), Copyright &copy; 2020 - 2024 Khue Doan.
Distributed under the GPLv3 License; see `LICENSE.md` and the [license page](docs/reference/license.md).

## Acknowledgements

- [khuedoan/homelab](https://github.com/khuedoan/homelab) and its contributors, the project this fork is built on
- [Ephemeral PXE server inspired by Minimal First Machine in the DC](https://speakerdeck.com/amcguign/minimal-first-machine-in-the-dc)
- [Argo CD usage and monitoring configuration in locmai/humble](https://github.com/locmai/humble)
- [README template](https://github.com/othneildrew/Best-README-Template)
- [Run the same Cloudflare Tunnel across many `cloudflared` processes](https://developers.cloudflare.com/cloudflare-one/tutorials/many-cfd-one-tunnel)
- [MAC address environment variable in GRUB config](https://askubuntu.com/questions/1272400/how-do-i-automate-network-installation-of-many-ubuntu-18-04-systems-with-efi-and)
- [Official k3s systemd service file](https://github.com/k3s-io/k3s/blob/master/k3s.service)
- [Official Cloudflare Tunnel examples](https://github.com/cloudflare/argo-tunnel-examples)
- [SSO configuration from xUnholy/k8s-gitops](https://github.com/xUnholy/k8s-gitops)
- [Pre-commit config from k8s-at-home/flux-cluster-template](https://github.com/k8s-at-home/flux-cluster-template)
- [Diátaxis technical documentation framework](https://diataxis.fr)
- [Official Terratest examples](https://github.com/gruntwork-io/terratest/tree/master/test)
- [App Template Helm chart by bjw-s](https://bjw-s-labs.github.io/helm-charts/docs/app-template)
- [Various application configurations in onedr0p/home-ops](https://github.com/onedr0p/home-ops)
