variable "namespace" {
  type        = string
  default     = "gateway"
  description = "Namespace that holds the Gateway, its EnvoyProxy config, the issued TLS secrets and the optional example app. (Envoy Gateway's own controller lives in `envoy-gateway-system`.)"
}

variable "chart_version" {
  type        = string
  default     = "v1.9.1"
  description = "envoyproxy/gateway-helm chart version. Ships the Gateway API CRDs (experimental channel, so TCPRoute is included). Bump deliberately: CRD upgrades are manual with helm."
}

variable "gateway_name" {
  type        = string
  default     = "main"
  description = "Name of the single Gateway this module manages. One Gateway == one Envoy Deployment == one LoadBalancer Service == one Linode NodeBalancer."
}

variable "cluster_issuer" {
  type        = string
  default     = "letsencrypt-prod"
  description = "cert-manager ClusterIssuer used (via the gateway-shim annotation) to issue a certificate per HTTPS listener."
}

variable "http_routes" {
  type = list(object({
    hostname        = string
    namespace       = string
    service         = string
    port            = number
    request_timeout = optional(string, "0s")
    path_prefixes   = optional(list(string), [])
  }))
  default     = []
  description = <<-EOS
    HTTP(S) hosts to expose. For each entry the module creates an HTTPS
    listener on 443 with `hostname`, a cert-manager-issued certificate, and
    an HTTPRoute in `namespace` forwarding to `service:port` (only the
    `path_prefixes` paths, when set). Plain HTTP on 80
    is redirected to HTTPS for every host. `request_timeout` is the Gateway
    API HTTPRoute `timeouts.request`; the default `0s` disables it (websocket
    / long-poll friendly, matches the old 1800s nginx read timeout in
    practice).
  EOS
}

variable "tcp_routes" {
  type = list(object({
    hostnames = list(string) # DNS names external-dns should publish for this listener
    namespace = string
    service   = string
    port      = number
    # Send PROXY v2 to the backend, carrying the client address Envoy saw
    # (the real one once `proxy_protocol = "on"`). The backend must accept it.
    proxy_protocol = optional(bool, false)
    # Its own TCP listener on this port instead of the `tcp_port` one (e.g.
    # 25 for SMTP). Raw TCP can't be told apart by hostname, so each listener
    # carries exactly one route.
    listener_port = optional(number)
  }))
  default     = []
  description = <<-EOS
    Raw TCP backends exposed on `tcp_port` (a single TCP listener; the
    backend does its own demux, e.g. mc-router routing Minecraft by handshake
    hostname). Each entry becomes a TCPRoute in `namespace` with the given
    hostnames published by external-dns against the Gateway address.
    `proxy_protocol = true` adds a BackendTrafficPolicy so Envoy prepends a
    PROXY v2 header to every connection it opens to that backend; enable it
    only once the backend accepts the header. `listener_port` puts the route
    on its own listener on that port instead of `tcp_port`. Each listener
    carries one route: no two routes may share a port.
  EOS
  validation {
    condition     = alltrue([for r in var.tcp_routes : r.listener_port == null ? true : (floor(r.listener_port) == r.listener_port && r.listener_port >= 1 && r.listener_port <= 65535 && !contains([80, 443], r.listener_port))])
    error_message = "listener_port must be a whole number 1-65535, and not 80 or 443 (the HTTP listeners)."
  }
}

variable "tcp_port" {
  type        = number
  default     = 25565
  description = "External port of the TCP listener used by `tcp_routes`."
}

variable "ipv6_ingress" {
  type        = bool
  default     = true
  description = "Ask ccm-linode to publish the NodeBalancer's IPv6 address too (`linode-loadbalancer-enable-ipv6-ingress`). Frontend only; no dual-stack cluster required. external-dns then publishes AAAA records alongside A."
}

variable "example_host" {
  type        = string
  default     = ""
  description = "If set, deploy a tiny `whoami` app in the module namespace and expose it at this hostname. Handy smoke test: it echoes the request headers it received."
}

variable "external_traffic_policy" {
  type        = string
  default     = "Cluster"
  description = <<-EOS
    `externalTrafficPolicy` on the Envoy data-plane Service. Envoy Gateway's
    own default is `Local`, which makes a node's NodePort answer only when an
    Envoy pod runs on that node — so the NodeBalancer marks every other node
    down and a single-replica gateway is one node-recycle away from an outage.
    `Local` preserves the client source IP, but behind a Linode NodeBalancer
    the source is the NB anyway, so it buys nothing here. `Cluster` lets every
    node forward to Envoy via kube-proxy: all NB backends healthy.
  EOS
  validation {
    condition     = contains(["Cluster", "Local"], var.external_traffic_policy)
    error_message = "external_traffic_policy must be Cluster or Local."
  }
}

variable "replicas" {
  type        = number
  default     = 2
  description = "Envoy data-plane replicas. 2 so a single node recycle (LKE upgrades cycle nodes) never leaves the cluster without an entrypoint; a preferred anti-affinity spreads them across nodes when the pool has more than one."
}

variable "proxy_protocol" {
  type        = string
  default     = "off"
  description = <<-EOS
    Real client IPs via PROXY protocol: `off`, `accept` or `on`.
    `accept` makes Envoy accept an optional PROXY header on every listener
    (no visible change). `on` also has the NodeBalancer send PROXY v2, so
    Envoy sees the client's address and passes it on in X-Forwarded-For.
    Roll out `accept` before `on`. In-cluster clients that kube-proxy
    short-circuits past the NodeBalancer keep working without a header.
    Use `on` only with a node firewall (modules/cloud_firewall): otherwise
    anyone reaching a NodePort directly can claim any client IP.
  EOS
  validation {
    condition     = contains(["off", "accept", "on"], var.proxy_protocol)
    error_message = "proxy_protocol must be off, accept or on."
  }
}

variable "tls_ecdh_curves" {
  type        = list(string)
  default     = ["X25519MLKEM768", "X25519", "P-256"]
  description = <<-EOS
    TLS key-exchange groups Envoy offers on the HTTPS listeners, in order of
    preference. The default puts the hybrid post-quantum X25519MLKEM768
    (RFC 10024) first, so clients that support it (current Chrome, Firefox,
    Safari, Go 1.24+, OpenSSL 3.5+) get a key exchange that recorded traffic
    can't be decrypted from later, and keeps X25519 and P-256 for everyone
    else. Envoy before 1.40 (Envoy Gateway v1.9.x ships 1.39) defaults to
    `X25519:P-256` only. An empty list leaves Envoy's own default.
  EOS
}

variable "access_log_strip_query" {
  type        = bool
  default     = true
  description = "Log request paths without their query strings in Envoy's access log (otherwise Envoy Gateway's default JSON format). Query strings can carry short-lived credentials such as signed URLs."
}
