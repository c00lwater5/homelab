# Networking

```mermaid
flowchart TD
  subgraph LAN[Home LAN 192.168.0.0/24]
    client[Laptop / phone]
    subgraph k8s[Kubernetes cluster]
      vip[kube-vip<br/>API 192.168.0.100:6443]
      nginx[ingress-nginx<br/>LoadBalancer 192.168.0.225]
      wg[WireGuard<br/>LoadBalancer 192.168.0.224]
      ts[Tailscale subnet router]
      cfd[cloudflared]
      svc[Service] --> pod[Pod]
      nginx --> svc
      cfd --> nginx
    end
    client -- "*.mukhtaar.org" --> nginx
    client -- kubectl --> vip
  end
  internet((Internet)) -- proxied hosts --> cf[Cloudflare]
  cfd -- outbound tunnel --> cf
  remote((Remote device)) -- UDP 51820 --> wg
  remote -- tailnet --> ts
```

## Components

| Component | Role |
| --- | --- |
| **Cilium** (CNI) | Pod networking, kube-proxy replacement (eBPF), LoadBalancer IP allocation from `192.168.0.224/27` and **L2 announcements** (ARP) so those IPs answer on the LAN. Hubble observes flows. |
| **kube-vip** | Holds the virtual IP `192.168.0.100` for the Kubernetes API, as a static pod on the control plane. `metal/kubeconfig.yaml` points at it. |
| **ingress-nginx** | One LoadBalancer IP, `192.168.0.225`, for all HTTP(S) apps. It routes by hostname to Services and terminates TLS. |
| **cert-manager** | Issues a Let's Encrypt certificate per Ingress through the DNS-01 challenge (`letsencrypt-prod` ClusterIssuer). |
| **external-dns** | Writes each Ingress hostname to Cloudflare DNS. |
| **cloudflared** | Keeps an outbound connection to Cloudflare. Requests for public hostnames come back through it to ingress-nginx, so no port is open on the router. |
| **WireGuard** | VPN server on `192.168.0.224` (UDP 51820, needs port forwarding and a private key). |
| **Tailscale** | Subnet router, an alternative VPN without port forwarding (needs an auth key). |

k3s's own flannel, kube-proxy, ServiceLB, network policy and Traefik are disabled
(`metal/roles/k3s/defaults/main.yml`); Cilium and ingress-nginx replace them.
Cilium talks to the API through k3s's local load balancer (`127.0.0.1:6444`).

## Address plan

| Range / address | Purpose |
| --- | --- |
| `192.168.0.4` | Workstation (Ansible, OpenTofu, PXE server) |
| `192.168.0.5`, `192.168.0.6` | node01, node02 |
| `192.168.0.100` | Kubernetes API VIP |
| `192.168.0.224/27` | LoadBalancer pool (`.224` WireGuard, `.225` ingress-nginx) |
| `10.0.0.0/8` | Pod IPs: Cilium `cluster-pool` IPAM, one /24 per node (node02 pods are `10.0.0.x`, node01 pods `10.0.1.x`) |
| `10.43.0.0/16` | Service ClusterIPs (k3s default; CoreDNS is `10.43.0.10`) |

Keep the VIP and the LoadBalancer pool outside the router's DHCP range.

## Request paths

**Private app on the LAN** (`grafana.mukhtaar.org`):

1. DNS: Cloudflare returns the A record `192.168.0.225` (unproxied, created by external-dns).
2. The client connects to `192.168.0.225:443`, and the node Cilium chose answers ARP for it.
3. ingress-nginx terminates TLS with the cert-manager certificate and proxies to the Grafana Service.

From outside the LAN the same name still resolves, but `192.168.0.225` is only
reachable over the VPN.

**Public app** (`draw.mukhtaar.org`, `chat.mukhtaar.org`):

1. DNS: a proxied CNAME to `homelab-tunnel.mukhtaar.org`, so the client talks to Cloudflare.
2. Cloudflare sends the request down the `homelab` tunnel to cloudflared.
3. cloudflared forwards `*.mukhtaar.org` to `https://ingress-nginx-controller.ingress-nginx`
   (with `noTLSVerify`), and ingress-nginx routes by hostname as usual.

**Inside the cluster**: pods reach each other through Services
(`<service>.<namespace>`), for example Argo CD reads Git from
`http://gitea-http.gitea:3000`, and Grafana reads logs from `http://loki.loki:3100`.

See [Cloudflare setup](../../installation/production/cloudflare.md) for the DNS and tunnel details.
