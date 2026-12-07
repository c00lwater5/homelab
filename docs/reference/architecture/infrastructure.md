# Infrastructure

## Hosts

The cluster runs on two VirtualBox 7.2 virtual machines on a single Windows host.
A third VM, the workstation (`DEVELOPMENT`), runs Ansible, OpenTofu and the
temporary PXE server. See [VirtualBox setup](../../installation/production/virtualbox.md)
for every VM setting and how to recreate them.

| Machine | Role | IP | Resources | OS |
| --- | --- | --- | --- | --- |
| `node01` (VM `NODE01`) | k3s server (control plane), tainted `node-role.kubernetes.io/control-plane:NoSchedule` | `192.168.0.5` | 6 vCPU, 8000 MB RAM (7.5 GiB usable) + 7.5 GiB zram swap, 150 GB disk, EFI | Fedora 44 |
| `node02` (VM `NODE02`) | k3s agent, the **only** node for ordinary workloads | `192.168.0.6` | 6 vCPU, 8000 MB RAM (7.5 GiB usable) + 7.5 GiB zram swap, 150 GB disk, EFI | Fedora 44 |
| workstation (VM `DEVELOPMENT`) | Ansible, OpenTofu, PXE server, `kubectl` | `192.168.0.4` | 8 vCPU, 4500 MB RAM, 40 GB disk, BIOS | Linux Mint 22.3 |

All three VMs use a bridged `virtio-net` adapter (`enp0s3` in the guests), so
they sit directly on the home LAN `192.168.0.0/24`. The nodes boot UEFI with
network boot first, so an empty disk installs itself over PXE.

Addresses reserved on the LAN:

| Address | Used for |
| --- | --- |
| `192.168.0.100` | Kubernetes API virtual IP (kube-vip), `control_plane_endpoint` |
| `192.168.0.224/27` | Cilium LoadBalancer IP pool |
| `192.168.0.224` | WireGuard Service |
| `192.168.0.225` | ingress-nginx Service: every `*.mukhtaar.org` web app |

Keep these out of your router's DHCP range.

## Software stack

| Layer | Component | Version | Notes |
| --- | --- | --- | --- |
| OS | Fedora Server | 44 | Installed by Kickstart over PXE; dnf-automatic updates; kured reboots |
| Kubernetes | k3s | v1.36.7 | etcd snapshots, secrets encryption; Traefik, ServiceLB, local-storage, kube-proxy, flannel disabled |
| API VIP | kube-vip | v1.3.2 | Static pod on node01, ARP announces `192.168.0.100` |
| CNI | Cilium | 1.20.5 | kube-proxy replacement, L2 announcements for LoadBalancer IPs, Hubble |
| GitOps | Argo CD | v3.6 | ApplicationSet over `system/`, `platform/`, `apps/` |
| Storage | Rook | v1.21.3 | Ceph Tentacle 20.2.5 |
| Ingress | ingress-nginx | chart 4.15 | Single LoadBalancer IP |
| Certificates | cert-manager | v1.21.3 | Let's Encrypt via Cloudflare DNS-01 |
| DNS | external-dns | chart 1.24 | Cloudflare provider, `upsert-only` |
| Databases | CloudNativePG | 1.30 | `gitea-db` (Postgres 17), `matrix-db` (Postgres 18) |
| Monitoring | kube-prometheus-stack, Grafana, Loki 3.6 + Alloy | | Alerts go to ntfy |

k3s, Cilium and kube-vip are applied by Ansible from `metal/`, **not** by Argo CD.
When you upgrade k3s, keep `k3s_version` in `metal/roles/k3s/defaults/main.yml`
in step with the live version. Cilium 1.20 supports Kubernetes up to 1.36, so
k3s 1.37 has to wait for Cilium 1.21.

## Storage

Rook runs a small Ceph cluster across both nodes:

- 3 monitors: with only two nodes, one node runs two of them (`allowMultiplePerNode`). node01 holds mons `c` and `d`.
- 2 OSDs, one per node, and every pool uses replica size 2 (`osd_pool_default_size: "2"`).
- 1 manager, pinned to node01, because node02 can't spare the memory for a standby.
- StorageClasses: `standard-rwo` (RBD, the default) and `standard-rwx` (CephFS).
  Both allow volume expansion and have VolumeSnapshotClasses.
- cephx keys are all AES256K, and only `aes256k` is allowed (`security.cephx.allowedCiphers`).
  Adding a client that can't do AES256K means putting `aes` back first.

Ceph daemons tolerate the control-plane taint, so node01 runs Ceph even though
it takes no ordinary pods. Monitors keep their data on the node's root disk,
and Ceph warns below 30 % free and stops a monitor at 5 %. If `MON_DISK_LOW`
appears, prune unused images: `k3s crictl rmi --prune` on the node.

## Capacity

node02 is the only node that schedules ordinary workloads, and it has ~7.5 GiB
of RAM. That is the main constraint of this cluster:

- No pod can be rescheduled anywhere else, so `kubectl drain node02` can never finish.
  Reboot it without draining (see [Operations](../../how-to-guides/operations.md)).
- Prometheus and the Ceph manager are pinned to node01 to save node02's memory.
- Heavy apps (Jellyfin, Ollama, Paperless, Speedtest) can be scaled to 0 when memory is tight.
- Before restarting anything big on node02, check `MemAvailable` and `/proc/pressure/memory`.

## Identity

```mermaid
flowchart LR
  user[User] --> grafana[Grafana] & gitea[Gitea]
  grafana -- OIDC --> dex[Dex<br/>dex.mukhtaar.org]
  gitea -- OIDC --> dex
  dex -- OIDC --> kanidm[Kanidm<br/>auth.mukhtaar.org]
  woodpecker[Woodpecker] -- OAuth2 --> gitea
```

Kanidm holds the users, groups and credentials (passkeys or password + TOTP).
Dex is the only OAuth2 client registered in Kanidm, and its scope map lets only
members of the **`editor`** group sign in. Grafana maps `editor` to the Admin
role. Woodpecker signs in through Gitea. See [User onboarding](../../getting-started/user-onboarding.md).

## Databases

Postgres runs on [CloudNativePG](https://cloudnative-pg.io):

| Cluster | Namespace | Postgres | Used by | Credentials |
| --- | --- | --- | --- | --- |
| `gitea-db` | `gitea` | 17 | Gitea | Secret `gitea-db-app` |
| `matrix-db` | `matrix` | 18 | Dendrite | Secret `matrix-db-app` (mounted as `~/.pgpass`) |

Each cluster has one instance on a 2 Gi `standard-rwo` volume and is defined in
the app's `templates/database.yaml`. Apps connect to `<cluster>-rw:5432`.
Check them with `kubectl -n gitea get cluster gitea-db`.

## Logs and metrics

- Prometheus scrapes every ServiceMonitor and PodMonitor, and Grafana has
  dashboards. Alertmanager sends alerts to the ntfy topic that `external/` configures.
- Alloy runs on both nodes, tails `/var/log/pods`, and pushes to Loki with the
  labels `namespace`, `pod`, `container`, `app` and `node`. In Grafana, open
  Explore → Loki and query, for example, `{namespace="gitea"}`.
