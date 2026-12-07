# Operations runbook

Day-to-day procedures for this two-node cluster, with the pitfalls found while
running it.

All commands run from the repository root inside the development shell
(`nix develop`), with:

```sh
export KUBECONFIG=$PWD/metal/kubeconfig.yaml
```

## How a change reaches the cluster

```mermaid
flowchart LR
  you[git push] --> gh[GitHub<br/>c00lwater5/homelab master]
  gh -- pull mirror, 10 min --> gitea[Gitea ops/homelab]
  gitea --> argo[Argo CD<br/>auto-sync, prune, self-heal]
  argo --> k8s[Cluster]
```

1. Commit and push to `master` on GitHub.
2. The Gitea pull mirror picks it up within 10 minutes. To skip the wait, open
   `https://git.mukhtaar.org/ops/homelab` → **Settings** → **Synchronize Now**.
3. Make Argo CD notice straight away:

    ```sh
    kubectl -n argocd annotate app <app> argocd.argoproj.io/refresh=hard --overwrite
    ```

4. Watch: `kubectl -n argocd get apps`, or `https://argocd.mukhtaar.org`
   (`admin`, password from `./scripts/argocd-admin-password`).

Things to know:

- **Self-heal** reverts any live `kubectl edit` of a field the chart sets. Change Git instead.
- **Prune** deletes anything removed from Git, **including PVCs**, whose volumes
  are then destroyed (`reclaimPolicy: Delete`). Before removing a chart or
  component that holds data, take a dump or backup, or patch its PV:
  `kubectl patch pv <pv> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'`.
- **Immutable fields**: if a chart changes a StatefulSet's selector or
  volumeClaimTemplates, the sync fails with `spec: Forbidden`. Delete the
  StatefulSet once (check its volumes first) and let Argo CD re-create it.
- **New CRD fields** in a chart bump (kube-prometheus-stack, Rook) can block
  server-side diff. Apply the chart's CRDs once:
  `kubectl apply --server-side --field-manager=argocd-controller --force-conflicts -f <crds>`.
- **Argo CD depends on Gitea, and Gitea on its database.** If `gitea-db` is
  down, Argo CD can't fetch, so fix Gitea first.
- `Chart.lock` and `charts/` are git-ignored; commit only `Chart.yaml` and `values.yaml`.

## Cluster health check

```sh
kubectl get nodes
kubectl top nodes
kubectl -n argocd get apps | grep -v "Synced *Healthy"
kubectl get pods -A | grep -vE "Running|Completed"
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph status
kubectl get cluster -A          # CloudNativePG databases
```

`tailscale` and `wireguard` show *Degraded* until their keys are added to
`extra_secrets` in `external/terraform.tfvars`.

## Rebooting a node

node02 is the only worker, so `kubectl drain` can never finish: evicted pods
have nowhere to go. Reboot **without draining**:

```sh
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd set noout
kubectl cordon node02
cd metal && ansible node02 -i inventories/prod.yml -b -m shell -B 60 -P 0 -a "sleep 3; systemctl reboot"
# wait until the node is Ready and Ceph shows all PGs active+clean
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph status
kubectl uncordon node02
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd unset noout
```

- `-m shell` is required: with the default command module, `-P 0` fails silently.
- node01 holds two of the three Ceph monitors, so rebooting it pauses Ceph I/O
  for about a minute.
- After node02 comes back, pods can show `Unknown` for ~3 minutes until the Ceph
  CSI plugin registers. If one still reports *an operation with the given Pod
  UUID already exists*, delete that pod.
- kured reboots nodes automatically after OS updates. If many pods are
  Pending, check whether node02 was left cordoned (annotation
  `weave.works/kured-reboot-in-progress`).

Before any restart on node02, check its memory headroom:

```sh
ansible node02 -i metal/inventories/prod.yml -m shell -a 'grep MemAvailable /proc/meminfo; cat /proc/pressure/memory'
```

## Full shutdown and start-up

1. `ceph osd set noout` (and optionally `nobackfill`, `norecover`, `norebalance`, `nodown`).
2. Power off node02, then node01:
   `ansible node02 -i metal/inventories/prod.yml -b -m shell -B 60 -P 0 -a "sleep 3; systemctl poweroff"`.
3. To start, power on node01, then node02. Wait for every PG to be
   `active+clean`, then unset the flags and uncordon any cordoned node.

See also [Cluster shutdown and startup](cluster-shutdown-and-startup.md).

## OS updates and disk space

- dnf-automatic installs updates, and kured reboots one node at a time when
  needed. A manual update: `ansible metal -i metal/inventories/prod.yml -b -m dnf -a "name=* state=latest"`,
  then reboot as above.
- Ceph monitors store their data on the root disk and warn (`MON_DISK_LOW`)
  below 30 % free. Upgrades pull many images, so prune unused ones:
  `ansible node02 -i metal/inventories/prod.yml -b -m shell -a "k3s crictl rmi --prune"`.

## Upgrading components

- **Charts and images** in `system/`, `platform/` and `apps/`: bump the version
  in `Chart.yaml` or `values.yaml`, render it with `helm template`, then push. Renovate opens
  pull requests on GitHub; check each diff before merging.
- **Ceph**: the image is pinned in `system/rook-ceph/values.yaml` (`cephImage`).
  Rook v1.21 supports Squid and Tentacle only, and `renovate.json5` holds Ceph
  below v21.
- **Rook**: one minor version at a time. Wait for `HEALTH_OK` between steps, and
  keep `ceph-csi-drivers` paired with the operator version Rook bundles.
- **k3s, Cilium, kube-vip**: change `metal/roles/*/defaults`, then run the
  `cluster.yml` play (or only the role). k3s goes one minor version at a time,
  and each step must be supported by Cilium and Rook.
- **Kanidm**: one minor version at a time. Back up first
  (`kubectl -n kanidm exec kanidm-0 -- kanidmd database backup -c /data/server.toml /data/pre-<version>.json`)
  and run `kanidmd domain upgrade-check -c /data/server.toml`.

## Databases (CloudNativePG)

```sh
kubectl -n gitea get cluster gitea-db
kubectl -n gitea exec -it gitea-db-1 -c postgres -- psql -U postgres -d gitea
```

Back up before risky changes:

```sh
kubectl -n gitea exec gitea-db-1 -c postgres -- pg_dump -U postgres -Fc gitea > gitea.dump
kubectl -n matrix exec matrix-db-1 -c postgres -- pg_dump -U postgres -Fc dendrite > matrix.dump
```

Keep dumps somewhere private (mode 600). Restore with `pg_restore` into a new
cluster, or use `bootstrap.initdb.import` as `platform/gitea/templates/database.yaml` does.

## Gitea specifics

- Gitea's queues are LevelDB files on `/data` (there's no Redis/valkey), and only
  one process can lock them, so the Deployment uses `strategy: Recreate`. Each
  update means about a minute of downtime.
- Removing a setting from `values.yaml` doesn't remove it from Gitea, for two reasons:
    - The chart writes its config Secret `gitea-inline-config` through `stringData`,
      and a key dropped from `stringData` stays in the Secret's `data` across syncs.
      Remove it by hand:
      `kubectl -n gitea patch secret gitea-inline-config --type=json -p '[{"op":"remove","path":"/data/<section>"}]'`
      (or remove just that line if the section has other keys).
    - The init container merges that Secret into `/data/gitea/conf/app.ini` and
      **never removes keys**, so delete the line from `app.ini` too, then restart Gitea.
- The config Job (`platform/gitea/files/config/`) creates the `ops`
  organisation and the mirrors. It skips repos that already match, so it never
  re-creates `ops/homelab`.

## Logs

Grafana → **Explore** → **Loki**:

```logql
{namespace="gitea", container="gitea"} |= "error"
{node="node02"} |~ "(?i)oom|killed"
```

Logs are kept for 14 days. Raw logs are still available with `kubectl logs`.

## Terraform (`external/`)

```sh
export KUBE_CONFIG_PATH=$PWD/metal/kubeconfig.yaml
make -C external plan
make -C external          # apply
```

Back up the state before provider upgrades or resource moves:
`tofu -chdir=external state pull > ~/.local/state/homelab-tfstate/$(date +%F).tfstate`.
The `kubernetes_secret_v1` resources can't be moved with `moved` blocks; use
`removed` (with `destroy = false`) plus `import` blocks instead.

## Admin credentials

| Account | How to get it | Notes |
| --- | --- | --- |
| Argo CD `admin` | `./scripts/argocd-admin-password` | Emergencies and first setup only |
| Kanidm `idm_admin` | `./scripts/kanidm-reset-password idm_admin` | Manages people, groups and OAuth2 clients |
| Kanidm `admin` | `./scripts/kanidm-reset-password admin` | System settings only |
| Gitea `gitea_admin` | Secret `gitea-admin-secret` in `gitea` | Also the Woodpecker admin |
| Grafana | SSO, as a member of `editor` | |

These are all-powerful accounts: use them for setup and emergencies, not daily work.
