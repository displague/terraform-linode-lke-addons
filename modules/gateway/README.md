## Gateway module (Envoy Gateway, Gateway API)

The cluster's single entrypoint: one `Gateway` → one Envoy Deployment → one
LoadBalancer Service → **one Linode NodeBalancer**. Replaces ingress-nginx
(unmaintained since March 2026) and the separate mc-router LoadBalancer.

Listeners on the one Gateway:

- `http/80` — redirects everything to HTTPS.
- `https/443` — one listener per hostname in `http_routes`; TLS terminated at
  Envoy with a certificate cert-manager issues via the gateway-shim
  (`cert-manager.io/cluster-issuer` annotation on the Gateway). DNS-01 is
  unaffected by the ingress layer.
- `tcp/<tcp_port>` — raw TCP for `tcp_routes` (Minecraft via mc-router, which
  demuxes by handshake hostname).

Client IPs are optional (`proxy_protocol`). A NodeBalancer is an L4 proxy, so
client IPs need PROXY protocol, which once forced the old `hairpin-proxy`
workaround: in-cluster clients calling a public hostname are short-circuited
by kube-proxy straight to Envoy, skipping the NodeBalancer that adds the
header. Envoy now accepts the header as *optional*, so those connections work
without it, while NodeBalancer traffic carries the real client address into
`X-Forwarded-For`.

Rollout:
1. Enable the node firewall (root `cloud_firewall_enabled`). Optional headers
   are only trustworthy when nothing but NodeBalancers can reach the
   NodePorts.
2. `proxy_protocol = "accept"`: Envoy accepts the header; nothing changes yet.
3. `proxy_protocol = "on"`: the NodeBalancer sends PROXY v2 on every port.
   Envoy strips it, so TCP backends see plain TCP.

Reverse the order to roll back.

### Inputs (root-level)

```hcl
gateway_enabled       = true
gateway_ipv6_ingress  = true   # AAAA on the NB too, no dual-stack needed
extra_http_routes = [
  { hostname = "app.example.com", namespace = "app", service = "app", port = 80 },
]
```

### Cutover (from ingress-nginx)

1. `gateway_enabled = true`, then `terraform apply -target=module.gateway`.
   Envoy Gateway, the Gateway, routes and certificates come up next to
   nginx. DNS is untouched. Verify with `curl --resolve host:443:<gw-ip>`.
2. `terraform apply` (no target). cert-manager's gateway-shim turns on,
   external-dns switches to the `gateway-httproute` / `gateway-tcproute`
   sources and re-points every host at the Gateway's NB, mc-router becomes
   ClusterIP behind the TCPRoute, the nginx Ingresses for jhub/triage are
   removed. Clients with cached DNS see a blip up to the TTL (180 s).
3. (historical) ingress-nginx and hairpin-proxy were removed from this
   module set once the Gateway owned DNS; their NodeBalancer was reaped
   (`preserve=false`). If you migrated from a fork that still has them,
   uninstall them and delete any orphaned NodeBalancer by hand (ccm-linode
   doesn't reap on Service type change).

### Upgrading Envoy Gateway

Helm won't upgrade CRDs in place. Before bumping `chart_version`, apply the
new release's CRDs manually (see the Envoy Gateway release notes), then
`terraform apply`.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.6 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | >= 3.0.0 |
| <a name="requirement_kubectl"></a> [kubectl](#requirement\_kubectl) | >= 1.19.0 |
| <a name="requirement_kubernetes"></a> [kubernetes](#requirement\_kubernetes) | >= 2.38.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_helm"></a> [helm](#provider\_helm) | >= 3.0.0 |
| <a name="provider_kubectl"></a> [kubectl](#provider\_kubectl) | >= 1.19.0 |
| <a name="provider_kubernetes"></a> [kubernetes](#provider\_kubernetes) | >= 2.38.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [helm_release.envoy_gateway](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [kubectl_manifest.client_traffic_policy](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.envoyproxy](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.example_deployment](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.example_service](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.gateway](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.gatewayclass](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.http_redirect](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.http_route](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.tcp_route](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubectl_manifest.tcp_route_proxy_protocol](https://registry.terraform.io/providers/gavinbunney/kubectl/latest/docs/resources/manifest) | resource |
| [kubernetes_namespace.gateway](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/namespace) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_access_log_strip_query"></a> [access\_log\_strip\_query](#input\_access\_log\_strip\_query) | Log request paths without their query strings in Envoy's access log (otherwise Envoy Gateway's default JSON format). Query strings can carry short-lived credentials such as signed URLs. | `bool` | `true` | no |
| <a name="input_chart_version"></a> [chart\_version](#input\_chart\_version) | envoyproxy/gateway-helm chart version. Ships the Gateway API CRDs (experimental channel, so TCPRoute is included). Bump deliberately: CRD upgrades are manual with helm. | `string` | `"v1.9.1"` | no |
| <a name="input_cluster_issuer"></a> [cluster\_issuer](#input\_cluster\_issuer) | cert-manager ClusterIssuer used (via the gateway-shim annotation) to issue a certificate per HTTPS listener. | `string` | `"letsencrypt-prod"` | no |
| <a name="input_example_host"></a> [example\_host](#input\_example\_host) | If set, deploy a tiny `whoami` app in the module namespace and expose it at this hostname. Handy smoke test: it echoes the request headers it received. | `string` | `""` | no |
| <a name="input_external_traffic_policy"></a> [external\_traffic\_policy](#input\_external\_traffic\_policy) | `externalTrafficPolicy` on the Envoy data-plane Service. Envoy Gateway's<br/>own default is `Local`, which makes a node's NodePort answer only when an<br/>Envoy pod runs on that node — so the NodeBalancer marks every other node<br/>down and a single-replica gateway is one node-recycle away from an outage.<br/>`Local` preserves the client source IP, but behind a Linode NodeBalancer<br/>the source is the NB anyway, so it buys nothing here. `Cluster` lets every<br/>node forward to Envoy via kube-proxy: all NB backends healthy. | `string` | `"Cluster"` | no |
| <a name="input_gateway_name"></a> [gateway\_name](#input\_gateway\_name) | Name of the single Gateway this module manages. One Gateway == one Envoy Deployment == one LoadBalancer Service == one Linode NodeBalancer. | `string` | `"main"` | no |
| <a name="input_http_routes"></a> [http\_routes](#input\_http\_routes) | HTTP(S) hosts to expose. For each entry the module creates an HTTPS<br/>listener on 443 with `hostname`, a cert-manager-issued certificate, and<br/>an HTTPRoute in `namespace` forwarding to `service:port` (only the<br/>`path_prefixes` paths, when set). Plain HTTP on 80<br/>is redirected to HTTPS for every host. `request_timeout` is the Gateway<br/>API HTTPRoute `timeouts.request`; the default `0s` disables it (websocket<br/>/ long-poll friendly, matches the old 1800s nginx read timeout in<br/>practice). | <pre>list(object({<br/>    hostname        = string<br/>    namespace       = string<br/>    service         = string<br/>    port            = number<br/>    request_timeout = optional(string, "0s")<br/>    path_prefixes   = optional(list(string), [])<br/>  }))</pre> | `[]` | no |
| <a name="input_ipv6_ingress"></a> [ipv6\_ingress](#input\_ipv6\_ingress) | Ask ccm-linode to publish the NodeBalancer's IPv6 address too (`linode-loadbalancer-enable-ipv6-ingress`). Frontend only; no dual-stack cluster required. external-dns then publishes AAAA records alongside A. | `bool` | `true` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | Namespace that holds the Gateway, its EnvoyProxy config, the issued TLS secrets and the optional example app. (Envoy Gateway's own controller lives in `envoy-gateway-system`.) | `string` | `"gateway"` | no |
| <a name="input_proxy_protocol"></a> [proxy\_protocol](#input\_proxy\_protocol) | Real client IPs via PROXY protocol: `off`, `accept` or `on`.<br/>`accept` makes Envoy accept an optional PROXY header on every listener<br/>(no visible change). `on` also has the NodeBalancer send PROXY v2, so<br/>Envoy sees the client's address and passes it on in X-Forwarded-For.<br/>Roll out `accept` before `on`. In-cluster clients that kube-proxy<br/>short-circuits past the NodeBalancer keep working without a header.<br/>Use `on` only with a node firewall (modules/cloud\_firewall): otherwise<br/>anyone reaching a NodePort directly can claim any client IP. | `string` | `"off"` | no |
| <a name="input_replicas"></a> [replicas](#input\_replicas) | Envoy data-plane replicas. 2 so a single node recycle (LKE upgrades cycle nodes) never leaves the cluster without an entrypoint; a preferred anti-affinity spreads them across nodes when the pool has more than one. | `number` | `2` | no |
| <a name="input_tcp_port"></a> [tcp\_port](#input\_tcp\_port) | External port of the TCP listener used by `tcp_routes`. | `number` | `25565` | no |
| <a name="input_tcp_routes"></a> [tcp\_routes](#input\_tcp\_routes) | Raw TCP backends exposed on `tcp_port` (a single TCP listener; the<br/>backend does its own demux, e.g. mc-router routing Minecraft by handshake<br/>hostname). Each entry becomes a TCPRoute in `namespace` with the given<br/>hostnames published by external-dns against the Gateway address.<br/>`proxy_protocol = true` adds a BackendTrafficPolicy so Envoy prepends a<br/>PROXY v2 header to every connection it opens to that backend; enable it<br/>only once the backend accepts the header. `listener_port` puts the route<br/>on its own listener on that port instead of `tcp_port`. Each listener<br/>carries one route: no two routes may share a port. | <pre>list(object({<br/>    hostnames = list(string) # DNS names external-dns should publish for this listener<br/>    namespace = string<br/>    service   = string<br/>    port      = number<br/>    # Send PROXY v2 to the backend, carrying the client address Envoy saw<br/>    # (the real one once `proxy_protocol = "on"`). The backend must accept it.<br/>    proxy_protocol = optional(bool, false)<br/>    # Its own TCP listener on this port instead of the `tcp_port` one (e.g.<br/>    # 25 for SMTP). Raw TCP can't be told apart by hostname, so each listener<br/>    # carries exactly one route.<br/>    listener_port = optional(number)<br/>  }))</pre> | `[]` | no |
| <a name="input_tls_ecdh_curves"></a> [tls\_ecdh\_curves](#input\_tls\_ecdh\_curves) | TLS key-exchange groups Envoy offers on the HTTPS listeners, in order of<br/>preference. The default puts the hybrid post-quantum X25519MLKEM768<br/>(RFC 10024) first, so clients that support it (current Chrome, Firefox,<br/>Safari, Go 1.24+, OpenSSL 3.5+) get a key exchange that recorded traffic<br/>can't be decrypted from later, and keeps X25519 and P-256 for everyone<br/>else. Envoy before 1.40 (Envoy Gateway v1.9.x ships 1.39) defaults to<br/>`X25519:P-256` only. An empty list leaves Envoy's own default. | `list(string)` | <pre>[<br/>  "X25519MLKEM768",<br/>  "X25519",<br/>  "P-256"<br/>]</pre> | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_gateway_name"></a> [gateway\_name](#output\_gateway\_name) | Name of the Gateway resource. |
| <a name="output_namespace"></a> [namespace](#output\_namespace) | Namespace holding the Gateway. |
<!-- END_TF_DOCS -->