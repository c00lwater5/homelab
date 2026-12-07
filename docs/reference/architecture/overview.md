# Overview

## Components

```
+--------------+
|    ./apps    |
|--------------|
|  ./platform  |
|--------------|       +------------+
|   ./system   |- - - -| ./external |
|--------------|       +------------+
|   ./metal    |
|--------------|
|   HARDWARE   |
+--------------+
```

Main components:

- `./metal`: bare metal management: PXE-install Fedora, then k3s, kube-vip and Cilium (Ansible)
- `./system`: critical cluster components: Argo CD, storage, ingress, certificates, DNS, monitoring, logging, databases operator
- `./platform`: shared services for hosting: Git (Gitea), CI (Woodpecker), registry (Zot), SSO (Kanidm + Dex), dashboards (Grafana), secrets
- `./apps`: user-facing applications
- `./external` (optional): externally managed resources: Cloudflare DNS, Tunnel and API tokens, ntfy, third-party secrets (OpenTofu)

Support components:

- `./docs`: all documentation, built into a searchable site with MkDocs
- `./scripts`: scripts that automate common tasks
- `./test`: Go tests and benchmarks

See [Repository structure](../repository-structure.md) for every folder in detail,
and [Infrastructure](infrastructure.md) for the hosts and versions.

## Provisioning flow

After editing the configuration files, a single `make` runs:

1. **`./metal`** (`make metal`):
    - Create an ephemeral, stateless PXE server (Docker Compose: dnsmasq + HTTP)
    - Wake the machines and install Fedora on all of them in parallel (Kickstart)
    - Build a Kubernetes cluster with k3s, kube-vip and Cilium
2. **`./system`** (`make system`): install Argo CD and the `root` ApplicationSet.
   From then on Argo CD deploys everything in `system/`, `platform/` and `apps/`
   from Git, including Argo CD itself.
3. **`./external`** (`make external`): create the Cloudflare tunnel, DNS record and
   API tokens, and write the Secrets that cert-manager, external-dns, cloudflared
   and alerting need.
4. **Smoke test and post-install** (`make smoke-test post-install`):
   `scripts/hacks` wires up what isn't GitOps yet (Gitea ↔ Dex, the Woodpecker
   OAuth app, the Kanidm `editor` group and `dex` client).

```mermaid
flowchart TD
  subgraph metal[./metal]
    pxe[PXE Server] -.-> linux[Fedora Server] --> k3s[k3s + kube-vip + Cilium]
  end

  subgraph system[./system]
    argocd[Argo CD and root ApplicationSet]
    nginx[ingress-nginx]
    rook-ceph[Rook Ceph]
    cert-manager
    external-dns[External DNS]
    cloudflared
    cnpg[CloudNativePG]
    obs[Prometheus / Loki / Alloy]
  end

  subgraph external[./external]
    letsencrypt[Let's Encrypt]
    cloudflare[Cloudflare]
    ntfy
  end

  letsencrypt -.-> cert-manager
  cloudflare -.-> cert-manager
  cloudflare -.-> external-dns
  cloudflare -.-> cloudflared
  ntfy -.-> obs

  subgraph platform[./platform]
    Gitea
    Woodpecker
    Zot
    Kanidm --> Dex
    Grafana
  end

  subgraph apps[./apps]
    homepage[Homepage]
    jellyfin[Jellyfin]
    matrix[Matrix]
    paperless[Paperless]
    more[...]
  end

  make[Run make] -- 1 --> metal -- 2 --> system -. 3 .-> platform -. 4 .-> apps
```

## Day-to-day flow

```mermaid
flowchart LR
  dev[git push] --> github[GitHub master]
  github -- pull mirror every 10 min --> gitea[Gitea ops/homelab]
  gitea --> argocd[Argo CD]
  argocd -- auto sync, prune, self-heal --> cluster[Cluster]
  renovate[Renovate GitHub app] -- pull requests --> github
```

See [Operations](../../how-to-guides/operations.md) for the runbook.
