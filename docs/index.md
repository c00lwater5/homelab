# Homelab

Infrastructure as Code and GitOps for the self-hosted services at `mukhtaar.org`.
Git is the source of truth: a push to `master` on GitHub is mirrored to the
in-cluster Gitea, and Argo CD applies it.

This is a fork of [khuedoan/homelab](https://github.com/khuedoan/homelab), kept on
Fedora, Ansible, Gitea, ingress-nginx, Cilium and Dex. The upstream site
(<https://homelab.khuedoan.com>) now describes a different, NixOS-based design; see
[Differences from upstream](reference/upstream-differences.md).

## At a glance

- **2 nodes** (VirtualBox VMs): `node01` control plane at `192.168.0.5`, `node02` worker at `192.168.0.6`
- **Kubernetes API**: `192.168.0.100` (kube-vip) · **web apps**: `192.168.0.225` (ingress-nginx)
- **Storage**: Rook Ceph (`standard-rwo`, `standard-rwx`) · **databases**: CloudNativePG
- **SSO**: Kanidm → Dex → Grafana, Gitea (→ Woodpecker)
- **Internet**: Cloudflare DNS for every app, Cloudflare Tunnel for the public ones

## Where to start

| I want to... | Read |
| --- | --- |
| Understand the layout of the repository | [Repository structure](reference/repository-structure.md) |
| Understand the machines, versions and storage | [Infrastructure](reference/architecture/infrastructure.md), [Networking](reference/architecture/networking.md) |
| Build the lab from scratch | [Prerequisites](installation/production/prerequisites.md) → [External resources](installation/production/external-resources.md) → [Cloudflare setup](installation/production/cloudflare.md) → [Configuration](installation/production/configuration.md) → [Deployment](installation/production/deployment.md) |
| Add a user | [User onboarding](getting-started/user-onboarding.md) |
| Deploy one of my own projects | [Develop and deploy your own projects](how-to-guides/deploy-your-own-projects.md) |
| Publish an app on the internet | [Expose services to the internet](how-to-guides/expose-services-to-the-internet.md) |
| Reboot, upgrade, debug | [Operations](how-to-guides/operations.md) |

The repository's `README.md` has the full overview, including the service list and tech stack.
