# Repository structure

The repository is the single source of truth for the cluster. Everything under
`system/`, `platform/` and `apps/` is deployed by Argo CD from Git. `metal/` and
`external/` are applied from a workstation, with Ansible and OpenTofu.

```
.
├── metal/        Layer 1: machines, OS, Kubernetes, CNI     (Ansible, run by hand)
├── system/       Layer 2: cluster infrastructure            (Argo CD)
├── platform/     Layer 3: shared services (Git, CI, SSO...) (Argo CD)
├── apps/         Layer 4: user-facing applications          (Argo CD)
├── external/     Cloud resources: Cloudflare, ntfy, secrets (OpenTofu, run by hand)
├── scripts/      Helper scripts for common admin tasks
├── test/         Go tests (smoke, integration, tools) and benchmarks
├── docs/         This documentation (MkDocs)
├── .woodpecker/  CI pipelines run by Woodpecker on pull requests
├── flake.nix     Nix development shell with every tool pinned
├── Makefile      Top-level entry point (make metal / system / external ...)
├── renovate.json5 Renovate dependency update rules
└── README.md
```

## How Argo CD finds applications

`system/argocd/values.yaml` defines one ApplicationSet called `root`. Its
generator turns **every directory** matching `system/*`, `platform/*` and
`apps/*` into an Argo CD Application:

- the Application name is the directory name (for example `gitea`),
- the destination namespace is also the directory name (created automatically),
- the source is the in-cluster Gitea mirror `http://gitea-http.gitea:3000/ops/homelab`, branch `master`,
- sync is automated with `prune: true` and `selfHeal: true`, using server-side apply.

Every directory is a small **umbrella Helm chart**: a `Chart.yaml` that pulls an
upstream chart as a dependency, a `values.yaml` that configures it (values go
under the dependency's name, for example `gitea:` or `app-template:`), and an
optional `templates/` folder for extra manifests (ExternalSecrets, database
clusters, PodMonitors...). Adding a directory deploys it, and deleting one
removes the app and everything it owns, **including its PersistentVolumeClaims
and their data**.

`Chart.lock` files and `charts/` folders are git-ignored; only `Chart.yaml` and
`values.yaml` are committed.

## `metal/`: bare metal, OS and Kubernetes

Applied with Ansible from the workstation (`make metal`, or `make -C metal boot`
/ `make -C metal cluster`). Argo CD does not manage anything here.

| Path | Contents |
| --- | --- |
| `inventories/prod.yml` | The production nodes: IP, MAC address, OS disk, network interface, plus `control_plane_endpoint` (kube-vip VIP `192.168.0.100`) and `load_balancer_ip_pool` (`192.168.0.224/27`). |
| `inventories/stag.yml` | A staging inventory (not used at the moment). |
| `group_vars/all.yml` | SSH user (`root`), SSH key path, DNS server. |
| `boot.yml` | Play 1: start the ephemeral PXE server and wake the machines so they install Fedora over the network. |
| `cluster.yml` | Play 2: prerequisites, k3s, automatic OS upgrades on every node, then Cilium from localhost. |
| `roles/pxe_server/` | Docker Compose PXE server: dnsmasq (DHCP proxy + TFTP) and an HTTP server, GRUB config and a Kickstart template that installs Fedora unattended. `files/data/` holds the downloaded ISO contents (git-ignored, ~2.4 GB). |
| `roles/wake/` | Sends Wake-on-LAN packets to the nodes. |
| `roles/prerequisites/` | Kernel parameters (inotify limits) every node needs. |
| `roles/k3s/` | Installs the pinned k3s binary (`k3s_version` in `defaults/main.yml`, now `v1.36.7+k3s1`), its config (Traefik, ServiceLB, local-storage, kube-proxy, flannel and network policy all disabled; secrets encryption on; control-plane taint) and the kube-vip static pod. Fetches `metal/kubeconfig.yaml`. |
| `roles/cilium/` | Installs Cilium (`cilium_version`, now 1.20.5) with Helm: kube-proxy replacement, L2 announcements, Hubble, plus the `CiliumLoadBalancerIPPool` and `CiliumL2AnnouncementPolicy` for LoadBalancer IPs. |
| `roles/automatic_upgrade/` | dnf-automatic configuration for unattended OS updates (kured then reboots nodes that need it). |
| `k3d-dev.yaml` | A local k3d cluster definition for development (k3s v1.37.3). |
| `kubeconfig.yaml` | The cluster admin kubeconfig (git-ignored, written by the k3s role). |

## `system/`: cluster infrastructure

Components the rest of the cluster depends on. Bootstrapped once by
`system/bootstrap.yml` (which installs Argo CD itself), then Argo CD manages
everything, including Argo CD.

| Directory | What it runs |
| --- | --- |
| `argocd/` | Argo CD and the `root` ApplicationSet that deploys every layer. `values-seed.yaml` is used on the very first install, before Gitea exists. |
| `cert-manager/` | cert-manager plus the `letsencrypt-prod` ClusterIssuer (ACME DNS-01 through Cloudflare). |
| `cloudflared/` | The Cloudflare Tunnel connector that forwards `*.mukhtaar.org` from Cloudflare to ingress-nginx. |
| `cloudnative-pg/` | The CloudNativePG operator, which runs the Postgres clusters of Gitea and Matrix. |
| `external-dns/` | Creates Cloudflare DNS records for every Ingress. |
| `ingress-nginx/` | The NGINX ingress controller, on the LoadBalancer IP `192.168.0.225`. |
| `kured/` | Reboots nodes after OS updates that need a restart. |
| `loki/` | Loki (single binary, 14-day retention, 10 Gi volume) and a Grafana Alloy DaemonSet that ships every pod's logs to it. |
| `monitoring-system/` | kube-prometheus-stack (Prometheus, Alertmanager, node-exporter, kube-state-metrics), the Grafana datasources, and alert forwarding to ntfy. |
| `rook-ceph/` | Rook operator, the Ceph cluster (Tentacle 20.2.5), the Ceph CSI drivers, snapshot-controller, and the `standard-rwo` (RBD, default) and `standard-rwx` (CephFS) StorageClasses. |
| `volsync-system/` | VolSync, for restic backups of volumes (see `make backup`). |

## `platform/`: shared services

| Directory | What it runs |
| --- | --- |
| `gitea/` | Gitea at `git.mukhtaar.org`, the Git server Argo CD reads from. Its database is a CloudNativePG cluster (`templates/database.yaml`). A config Job (`files/config/`) creates the `ops` organisation and the `ops/homelab` pull mirror of GitHub. |
| `kanidm/` | Kanidm at `auth.mukhtaar.org`, the identity provider (users, groups, passkeys). |
| `dex/` | Dex at `dex.mukhtaar.org`, the OIDC broker that Grafana and Gitea sign in through; it delegates to Kanidm. |
| `grafana/` | Grafana at `grafana.mukhtaar.org`, with SSO through Dex (Kanidm `editor` group → Grafana Admin). |
| `woodpecker/` | Woodpecker CI at `ci.mukhtaar.org`, signing in with Gitea; pipeline steps run as Kubernetes pods. |
| `zot/` | Zot container registry at `registry.mukhtaar.org` (no authentication yet). |
| `external-secrets/` | External Secrets Operator, which copies secrets into app namespaces. |
| `global-secrets/` | The `global-secrets` namespace: a secret generator Job (random passwords listed in `files/secret-generator/config.yaml`) and the `global-secrets` ClusterSecretStore apps read from. |

## `apps/`: applications

| Directory | Application | URL |
| --- | --- | --- |
| `actualbudget/` | Actual Budget | `budget.mukhtaar.org` |
| `excalidraw/` | Excalidraw whiteboard | `draw.mukhtaar.org` (public, through the tunnel) |
| `homepage/` | Homepage dashboard | `home.mukhtaar.org` |
| `jellyfin/` | Jellyfin media server | `jellyfin.mukhtaar.org` |
| `matrix/` | Dendrite homeserver and Element web, with a CloudNativePG database | `matrix.mukhtaar.org`, `chat.mukhtaar.org` (public) |
| `ollama/` | Ollama and a web UI | `ollama.mukhtaar.org` |
| `pairdrop/` | PairDrop file sharing | `drop.mukhtaar.org` |
| `paperless/` | Paperless-ngx with Redis | `paperless.mukhtaar.org` |
| `speedtest/` | OpenSpeedTest | `speedtest.mukhtaar.org` |
| `tailscale/` | Tailscale subnet router (needs an auth key) | n/a |
| `wireguard/` | WireGuard server on `192.168.0.224` (needs a private key) | n/a |

Most apps use the [bjw-s app-template](https://bjw-s-labs.github.io/helm-charts/docs/app-template/)
chart, so they all follow the same values layout.

## `external/`: cloud resources

OpenTofu configuration, state in Terraform Cloud (organisation `mukhtaar_org`,
workspace `homelab-external`, local execution). Run with `make external` or
`make -C external plan|apply`. See [Cloudflare setup](../installation/production/cloudflare.md).

| Path | Contents |
| --- | --- |
| `versions.tf`, `main.tf`, `variables.tf` | Providers (cloudflare 5.30, kubernetes 3.6), backend and module wiring. |
| `modules/cloudflare/` | The `homelab` Cloudflare Tunnel, the `homelab-tunnel.mukhtaar.org` CNAME, two scoped API tokens (external-dns and cert-manager), and the Kubernetes Secrets that hold them and the tunnel credentials. |
| `modules/ntfy/` | The `webhook-transformer` Secret (ntfy URL and topic) used for alerts. |
| `modules/extra-secrets/` | The `external` Secret in `global-secrets` for third-party secrets that can't be generated (WireGuard key, Tailscale auth key, restic credentials). |
| `namespaces.yml` | Creates the namespaces those Secrets live in before OpenTofu runs. |
| `terraform.tfvars.example` | Template for `terraform.tfvars` (git-ignored; holds your credentials). |

## `scripts/`

| Script | Purpose |
| --- | --- |
| `onboard-user USER "Full Name" EMAIL` | Creates a Kanidm person, adds them to `editor` and prints a credential reset link. See [User onboarding](../getting-started/user-onboarding.md). |
| `kanidm-reset-password ACCOUNT` | Recovers a Kanidm system account (`admin` or `idm_admin`) and prints a new password. |
| `argocd-admin-password` | Prints the Argo CD `admin` password. |
| `hacks` | Post-install wiring that has no GitOps equivalent yet: the Woodpecker OAuth app in Gitea, the Dex auth source in Gitea, the Kanidm `editor` group and `dex` OAuth2 client. Run by `make post-install`. |
| `new-service NAME` | Creates an `apps/NAME/` skeleton (`Chart.yaml` + empty `values.yaml`). |
| `get-status` | Lists ApplicationSets, Applications and Ingresses. |
| `get-dns-config` | Lists every Ingress host with its IP, for a manual DNS setup. |
| `get-wireguard-config PEER` | Shows a WireGuard peer's QR code and config file. |
| `backup` | Sets up or restores VolSync restic backups of a PVC (`make backup` / `make restore`). |
| `configure` | First-time configuration of a fresh fork (domain, seed repo, timezone, IP range). |
| `helm-diff` | Renders the Helm diff of a pull request (used by Woodpecker). |
| `pxe-logs`, `take-screenshots` | PXE debugging and documentation screenshots. |

## `test/`, `.woodpecker/` and tooling

- `test/`: Go tests run with `make test` (`smoke_test.go`, `integration_test.go`,
  `external_test.go`, `tools_test.go`), plus Kubernetes Jobs for benchmarks
  (`benchmark/storage` with dbench, `benchmark/security` with kube-bench).
- `.woodpecker/`: `static-checks.yaml` (pre-commit, tool versions) and
  `helm-diff.yaml` (posts the rendered diff of `system`, `platform` and `apps`
  on pull requests).
- `flake.nix` / `flake.lock`: the development shell (`nix develop`) with kubectl,
  helm, ansible, OpenTofu, go, kanidm CLI and the rest. `.envrc` loads it
  automatically with direnv.
- `.pre-commit-config.yaml`, `.yamllint.yaml`: lint rules (`make git-hooks`
  installs the hooks).
- `renovate.json5`: Renovate rules (the Renovate GitHub app runs against the
  GitHub repository).
