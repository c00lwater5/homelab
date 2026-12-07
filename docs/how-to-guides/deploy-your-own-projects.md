# Develop and deploy your own projects

This guide takes a project that lives in its **own** Git repository (a web app,
an API, a bot...) from code to running on the cluster:

```mermaid
flowchart LR
  dev[Your repo] -- git push --> gitea[Gitea<br/>git.mukhtaar.org]
  gitea -- webhook --> wp[Woodpecker CI<br/>ci.mukhtaar.org]
  wp -- build + push image --> zot[Zot registry<br/>registry.mukhtaar.org]
  homelab[homelab repo<br/>apps/myapp] -- Argo CD --> k8s[Cluster]
  zot -- pull image --> k8s
```

1. Develop and test locally.
2. Host the code in Gitea so Woodpecker can build it.
3. Build and push a container image to the private registry.
4. Describe the deployment in the homelab repo (`apps/myapp/`). Argo CD deploys it.

## 1. Develop locally

Any workflow works. For Kubernetes-specific testing, use a throwaway local
cluster instead of the real one:

```sh
nix develop                                   # k3d, kubectl, helm, docker...
k3d cluster create --config metal/k3d-dev.yaml
export KUBECONFIG="$(k3d kubeconfig write homelab-dev)"
helm template apps/myapp | kubectl apply -f -  # or helm install
k3d cluster delete homelab-dev
```

The k3d cluster maps ports 80 and 443 to your machine, but it doesn't have the
homelab's ingress, certificates or storage. Use it to check that manifests apply
and the container starts.

## 2. Host the code in Gitea

Woodpecker is connected to Gitea, so the repository needs to be on
`git.mukhtaar.org`:

- **New project**: sign in to Gitea (Sign in with Dex), click **+ → New Repository**,
  then `git remote add origin https://git.mukhtaar.org/<you>/myapp.git` and push.
- **Project already on GitHub**: push to both remotes, so every `git push`
  updates both (see [Use both GitHub and Gitea](use-both-github-and-gitea.md)):

    ```sh
    git remote set-url --add --push origin https://git.mukhtaar.org/<you>/myapp.git
    git remote set-url --add --push origin git@github.com:<you>/myapp.git
    ```

- **Read-only mirror managed as code**: add it to
  `platform/gitea/files/config/config.yaml` next to `homelab`. The config Job
  creates the mirror, and leaves alone any repo that already matches its config:

    ```yaml
    repositories:
      - name: myapp
        owner: ops
        private: false
        migrate:
          source: https://github.com/<you>/myapp
          mirror: true
    ```

## 3. Build the image with Woodpecker

1. Open `https://ci.mukhtaar.org`, sign in (through Gitea), click **Add repository**
   and enable `myapp`. Woodpecker adds a webhook to the Gitea repo.
2. Add a pipeline to the project, `.woodpecker/build.yaml`:

    ```yaml
    when:
      - event: push
        branch: main

    steps:
      image:
        image: woodpeckerci/plugin-kaniko
        settings:
          registry: registry.mukhtaar.org
          repo: myapp
          tags:
            - latest
            - ${CI_COMMIT_SHA:0:8}
          cache: true
    ```

3. Push. The pipeline runs as pods in the `woodpecker` namespace (Kubernetes
   backend, up to 10 workflows per agent), and the image appears at
   `registry.mukhtaar.org/myapp:<sha>`.

Kaniko builds from the `Dockerfile` without privileged containers. The registry
has **no authentication yet**, so no credentials are needed, but anyone on the
LAN can push too. Keep secrets out of images.

!!! tip "Check the registry"

    ```sh
    curl -s https://registry.mukhtaar.org/v2/_catalog
    curl -s https://registry.mukhtaar.org/v2/myapp/tags/list
    ```

## 4. Deploy with Argo CD

### Option A (recommended): an app directory in this repo

Every directory under `apps/` becomes an Argo CD Application in its own
namespace. Scaffold one:

```sh
./scripts/new-service myapp
```

Edit `apps/myapp/Chart.yaml` to use app-template, like every other app:

```yaml
apiVersion: v2
name: myapp
version: 0.0.0
dependencies:
  - name: app-template
    version: 5.3.0
    repository: https://bjw-s-labs.github.io/helm-charts
```

And `apps/myapp/values.yaml`:

```yaml
app-template:
  controllers:
    main:
      containers:
        main:
          image:
            repository: registry.mukhtaar.org/myapp
            tag: 1a2b3c4d          # pin a commit tag, not latest
          resources:
            requests: {cpu: 10m, memory: 64Mi}
            limits: {memory: 256Mi}
  service:
    main:
      controller: main
      ports:
        http:
          port: 8080
  ingress:
    main:
      className: nginx
      annotations:
        cert-manager.io/cluster-issuer: letsencrypt-prod
        # Uncomment to publish on the internet through Cloudflare Tunnel:
        # external-dns.alpha.kubernetes.io/target: homelab-tunnel.mukhtaar.org
        # external-dns.alpha.kubernetes.io/cloudflare-proxied: "true"
      hosts:
        - host: &host myapp.mukhtaar.org
          paths:
            - path: /
              pathType: Prefix
              service:
                identifier: main
                port: http
      tls:
        - hosts: [*host]
          secretName: myapp-tls-certificate
  # Only if the app keeps data:
  persistence:
    data:
      accessMode: ReadWriteOnce
      size: 1Gi
      globalMounts:
        - path: /data
```

Render it before committing:

```sh
cd apps/myapp && helm dependency build && helm template myapp . -n myapp | less
```

Then commit and push to GitHub `master`. The change flows
GitHub → Gitea mirror (every 10 minutes, or **Synchronize Now** in the mirror's
settings) → Argo CD, which creates the `myapp` Application and namespace. Within
minutes external-dns creates `myapp.mukhtaar.org` and cert-manager issues its
certificate.

To ship a new version, change `tag:` to the new commit tag and push. Renovate
runs on GitHub and can't see the private registry, so it won't bump these tags.

### Option B: manifests in the project's own repo

If the project carries its own Helm chart or manifests, point an Argo CD
Application at it. Put the Application in a directory of this repo so it's still
GitOps-managed, for example `apps/myapp/templates/application.yaml` (with a
minimal `Chart.yaml` and an empty `values.yaml`):

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: myapp-upstream
  namespace: argocd          # Argo CD only watches its own namespace
spec:
  project: default
  source:
    repoURL: http://gitea-http.gitea:3000/<owner>/myapp
    targetRevision: main
    path: deploy             # folder with the chart or manifests
  destination:
    name: in-cluster
    namespace: myapp
  syncPolicy:
    automated: {prune: true, selfHeal: true}
    syncOptions: [CreateNamespace=true, ServerSideApply=true]
```

Use the in-cluster Gitea URL, as the homelab repo does. A **private** repository
also needs credentials in Argo CD: a Secret in `argocd` labelled
`argocd.argoproj.io/secret-type: repository`, created from an ExternalSecret.

## Secrets for your app

Don't commit secrets. Two mechanisms exist:

- **Generated** (passwords, keys): add an entry to
  `platform/global-secrets/files/secret-generator/config.yaml`:

    ```yaml
    - name: myapp.db
      data:
        - key: password
          length: 32
          special: false
    ```

- **Third-party** (API tokens): add them to `extra_secrets` in
  `external/terraform.tfvars` and apply `external/`. They land in the `external`
  Secret of `global-secrets`.

Then read the secret into your namespace with an ExternalSecret in
`apps/myapp/templates/`:

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: myapp-secrets
  namespace: {{ .Release.Namespace }}
spec:
  secretStoreRef:
    kind: ClusterSecretStore
    name: global-secrets
  target:
    name: myapp-secrets
  data:
    - secretKey: DB_PASSWORD
      remoteRef:
        key: myapp.db
        property: password
```

## A database for your app

Don't run your own Postgres StatefulSet. Declare a CloudNativePG cluster in
`apps/myapp/templates/database.yaml`, copying `platform/gitea/templates/database.yaml`
without its `import` section. The operator creates the database, the owner and a
`<cluster>-app` Secret with `username`, `password`, `host`, `uri` and `pgpass`.
Connect to `<cluster>-rw:5432`.

## Checklist and pitfalls

- **Memory**: node02 is the only worker and has ~7.5 GiB. Always set requests
  and a memory limit, and check `kubectl top nodes` first.
- **Deleting `apps/myapp` deletes its volumes.** Argo CD prunes the PVCs, and
  `standard-rwo` volumes are reclaim `Delete`. Back up first, or patch the PV to
  `Retain`.
- **One writer on a ReadWriteOnce volume**: if the app locks files on its volume
  (SQLite, LevelDB...), set `strategy: Recreate` on the controller, or rolling
  updates deadlock.
- **Hostname**: anything under `*.mukhtaar.org` gets DNS and a certificate
  automatically. Without the tunnel annotations it resolves to `192.168.0.225`,
  which is reachable only on the LAN or over the VPN.
- **Sign-in**: to protect a private app with SSO, configure it as a Dex static
  client (see [User onboarding](../getting-started/user-onboarding.md#adding-a-new-group-or-sso-app)).
