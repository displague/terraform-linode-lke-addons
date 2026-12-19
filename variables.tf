variable "external_dns_token_expiry" {
  description = "Expiry date for the Linode API token used by external-dns. RFC3339 format."
  type        = string
}
variable "linode_token" {
  type        = string
  description = "Your Linode API Authentication Token."
}
variable "issuer_email" {
  type        = string
  description = "An email address for ACME certificate registration."
}
variable "example_host" {
  type        = string
  description = "If set, an ingress will be created with this hostname used. The domain should be one managed by your Linode account."
}

variable "region" {
  type        = string
  description = "Linode region for the LKE cluster. Changing it on an existing cluster forces a replacement."
  default     = "us-central"
}

variable "k8s_version" {
  type        = string
  description = "LKE K8s Version. Keep within Linode's currently-supported window (`linode-cli lke versions-list`)."
  default     = "1.37"
}

variable "cloud_firewall_enabled" {
  type        = bool
  default     = false
  description = <<-EOS
    Install Linode's cloud-firewall-controller (modules/cloud_firewall), which
    keeps every node, including future ones, attached to a Cloud Firewall that
    only admits the LKE control plane, the nodes and NodeBalancers. Without
    it, NodePorts are reachable from the internet, bypassing the
    NodeBalancer. Uses LKE's existing API credential; no new token.
  EOS
}

variable "longhorn_enabled" {
  type        = bool
  default     = false
  description = "Whether Longhorn should be installed"
}

variable "cosi_enabled" {
  type        = bool
  default     = false
  description = <<-EOS
    Install the Linode COSI driver (modules/cosi): a Linode API token scoped to
    `object_storage:read_write` and the linode-cosi-driver Helm chart.
  EOS
}

variable "cosi_token_expiry" {
  type        = string
  default     = null
  description = "Expiry date for the Linode API token used by linode-cosi-driver (RFC3339 format). Defaults to `external_dns_token_expiry` when `null`."
}

variable "gh_token" {
  type        = string
  default     = ""
  description = "GH token for triage party"
  sensitive   = true
}
variable "gh_admin_users" {
  default     = []
  description = "GH admin_users for JupyterHub"
  type        = list(string)
}

variable "triage_host" {
  type        = string
  default     = ""
  description = "hostname where triage party will reside"
}

variable "triage_namespace" {
  type        = string
  default     = "triage"
  description = "Namespace for Triage Party."
}

variable "triage_name" {
  type        = string
  default     = "Triage"
  description = "Display name Triage Party shows for this site."
}

variable "triage_repos" {
  type        = list(string)
  default     = []
  description = "GitHub repositories Triage Party reads, as https://github.com/org/repo URLs. Empty leaves Triage Party uninstalled."
}

variable "mc_router_enabled" {
  type        = bool
  description = <<-EOS
    When true, deploy `modules/mc_router` (a single LoadBalancer that routes
    all minecraft traffic by handshake hostname) and force every entry in
    `var.minecraft` to `service_type = ClusterIP`. Consolidates N per-server
    NodeBalancers down to one. Requires clients to keep dialing the same
    per-server hostnames.
  EOS
  default     = false
}


variable "minecraft" {
  type = list(object(
    {
      namespace     = string
      port          = number
      ops           = string
      motd          = string
      hostname      = string
      claim         = string
      mc_version    = optional(string, "LATEST")
      service_type  = optional(string, "LoadBalancer")
      scale_to_zero = optional(bool, false)
    }
  ))
  description = <<-EOT
A list of minecraft servers to deploy. Each object should have the following fields:
- namespace: the namespace of the minecraft server
- port: the port to run the minecraft server on
- ops: a list of minecraft usernames that will receive ops
- motd: the minecraft MOTD
- hostname: the hostname where minecraft will run
- claim: existing claim
- mc_version: (optional) itzg image `VERSION` — pin to a specific minecraft
  version like "1.21.8" when restoring a world from a much older DataVersion.
  Defaults to "LATEST".
- scale_to_zero: (optional) run the server as a StatefulSet on the same PVC
  that mc-router wakes on a player login and scales to 0 when idle. Needs
  `mc_router_enabled` and `mc_router_autoscale`. Switch one server at a time
  (modules/mc_router/README.md).
EOT
}

variable "jhub_hostname" {
  type        = string
  default     = ""
  description = "hostname for jupyter hub"
}

variable "jhub_parked" {
  type        = bool
  default     = false
  description = "Park JupyterHub: uninstall the hub and proxy but keep its namespace, volumes and route (it answers an error). Set false and apply to bring it back."
}

variable "jhub_client_id" {
  type        = string
  default     = ""
  description = "GH client_id for jhub"
}
variable "jhub_client_secret" {
  type        = string
  default     = ""
  description = "GH client_secret for jhub"
}
variable "jhub_db_volume" {
  type        = string
  default     = ""
  description = "PVC name for Hub DB Volume"
}

variable "kubeconfig_path" {
  type        = string
  default     = null
  description = <<-EOS
    Where to write the cluster's kubeconfig, which the kubernetes, kubectl
    and helm providers read. Defaults to `kube.config` in this module's
    directory. Set it when calling this repository as a module (for example
    `"$${path.root}/kube.config"`), so a CI job can fetch the kubeconfig from
    the Linode API before `terraform plan` on a fresh runner.
  EOS
}

variable "lke_acl_enabled" {
  type        = bool
  default     = false
  description = <<-EOS
    Manage the LKE control-plane ACL from terraform. When `false` the module
    leaves the ACL untouched (Cloud UI / API manages it). When `true`,
    terraform applies the enabled=true policy with the ipv4 / ipv6 lists
    below plus (optionally) the caller's current public IP.
  EOS
}

variable "lke_acl_allow_my_ip" {
  type        = bool
  default     = false
  description = <<-EOS
    Also add whatever public IPv4 the terraform-runner has right now to the
    ACL allow list. Uses `data "http"` against ipv4.icanhazip.com. Handy for
    home / office runners on residential NAT — but be aware the IP can
    change, in which case a subsequent apply is needed to keep access.
    Ignored if `lke_acl_enabled = false`.
  EOS
}

variable "lke_acl_ipv4" {
  type        = list(string)
  default     = []
  description = "IPv4 CIDRs to allow through the LKE control-plane ACL. Ignored if `lke_acl_enabled = false`."
}

variable "lke_acl_ipv6" {
  type        = list(string)
  default     = []
  description = "IPv6 CIDRs to allow through the LKE control-plane ACL. Ignored if `lke_acl_enabled = false`."
}

variable "gateway_enabled" {
  type        = bool
  default     = true
  description = <<-EOS
    Front the cluster with a single Gateway API Gateway (modules/gateway,
    Envoy Gateway) instead of ingress-nginx + a separate mc-router
    LoadBalancer. When true: HTTPRoutes are created for the jhub / triage /
    example hosts and `extra_http_routes`, a TCPRoute fronts mc-router
    (which drops to ClusterIP), cert-manager's gateway-shim is enabled, and
    external-dns switches to the gateway-httproute / gateway-tcproute
    sources. This is the cluster's only entrypoint; set false only if you
    bring your own ingress.
  EOS
}

variable "gateway_ipv6_ingress" {
  type        = bool
  default     = true
  description = "Publish an IPv6 address on the Gateway's NodeBalancer too (frontend only; no dual-stack cluster needed). external-dns then adds AAAA records."
}

variable "gateway_proxy_protocol" {
  type        = string
  default     = "off"
  description = "Real client IPs at the Gateway via PROXY protocol: `off`, `accept` (Envoy accepts an optional header) or `on` (the NodeBalancer also sends it). Roll out `accept` before `on`, and enable `cloud_firewall_enabled` first. See modules/gateway."
  validation {
    condition     = contains(["off", "accept", "on"], var.gateway_proxy_protocol)
    error_message = "gateway_proxy_protocol must be off, accept or on."
  }
}

variable "gateway_tls_ecdh_curves" {
  type        = list(string)
  default     = ["X25519MLKEM768", "X25519", "P-256"]
  description = "TLS key-exchange groups the Gateway offers on its HTTPS listeners, most preferred first. The default adds hybrid post-quantum X25519MLKEM768 ahead of X25519 and P-256; an empty list leaves Envoy's default (`X25519:P-256` before Envoy 1.40). See modules/gateway."
}

variable "mc_router_autoscale" {
  type        = bool
  default     = false
  description = <<-EOS
    Let mc-router scale minecraft servers to zero. mc-router then routes from
    Service annotations instead of a static mapping (every server keeps its
    hostname) and may scale the servers whose `var.minecraft` entry sets
    `scale_to_zero`; the others are routed but never scaled. Needs
    `mc_router_enabled`. See modules/mc_router.
  EOS
}

variable "mc_router_proxy_protocol" {
  type        = string
  default     = "off"
  description = "Real client IPs at mc-router via PROXY protocol: `off`, `accept` (mc-router accepts an optional header) or `on` (Envoy's TCPRoute, or mc-router's own NodeBalancer without a Gateway, also sends it). Roll out `accept` before `on`. With the Gateway, the IPs are only real once `gateway_proxy_protocol = \"on\"`. The minecraft servers themselves still see mc-router's pod IP. See modules/mc_router."
  validation {
    condition     = contains(["off", "accept", "on"], var.mc_router_proxy_protocol)
    error_message = "mc_router_proxy_protocol must be off, accept or on."
  }
}

variable "extra_http_routes" {
  type = list(object({
    hostname        = string
    namespace       = string
    service         = string
    port            = number
    request_timeout = optional(string, "0s")
    path_prefixes   = optional(list(string), [])
  }))
  default     = []
  description = "Additional HTTP(S) hosts to route through the Gateway to an existing in-cluster Service (`namespace/service:port`). Each gets its own HTTPS listener + certificate. Set `path_prefixes` to route only those paths (the Gateway returns 404 for the rest), e.g. a sandbox origin that should serve nothing but `/apps/`."
}

variable "extra_tcp_routes" {
  type = list(object({
    hostnames      = list(string)
    namespace      = string
    service        = string
    port           = number
    proxy_protocol = optional(bool, false)
    listener_port  = optional(number)
  }))
  default     = []
  description = "Additional raw TCP Services to expose through the Gateway (`namespace/service:port`). `hostnames` are published by external-dns against the Gateway address. `listener_port` gives the route its own listener on that port (e.g. 25 for SMTP). Each listener carries one route, so set it unless nothing else (such as mc-router) uses `tcp_port`. `proxy_protocol = true` makes Envoy send a PROXY v2 header carrying the client address; set it only once the backend accepts the header, and only with `cloud_firewall_enabled`."
}

variable "dockerhub_username" {
  type        = string
  default     = ""
  description = "Docker Hub username for authenticated image pulls. Empty pulls anonymously (rate-limited per IP)."
}

variable "dockerhub_token" {
  type        = string
  default     = ""
  sensitive   = true
  description = "Docker Hub personal access token (read-only on public repositories is enough). Used with dockerhub_username."
}

variable "dockerhub_token_expiry" {
  type        = string
  default     = ""
  description = "When dockerhub_token expires, RFC3339 (e.g. 2027-10-09T00:00:00Z). Plans fail once it has passed and warn in the 30 days before. Empty skips the check."
  validation {
    condition     = var.dockerhub_token_expiry == "" || can(timeadd(var.dockerhub_token_expiry, "0s"))
    error_message = "dockerhub_token_expiry must be an RFC3339 timestamp, e.g. 2027-10-09T00:00:00Z."
  }
}

variable "github_runner_scale_sets" {
  type = map(object({
    config_url     = string
    min_runners    = optional(number, 0)
    max_runners    = optional(number, 2)
    cpu_request    = optional(string, "500m")
    memory_request = optional(string, "1Gi")
    memory_limit   = optional(string, "3Gi")
    # The dind sidecar (service containers, docker builds). null leaves it
    # unbounded, as before; a limit makes a runaway job fail inside its own
    # pod instead of pushing the node out of memory. Needs image_cache or
    # toolchain_cache enabled; a limit alone also sets the request to it.
    dind_memory_request = optional(string)
    dind_memory_limit   = optional(string)
  }))
  default     = {}
  description = <<-EOS
    Self-hosted GitHub Actions runner scale sets (modules/github_runners),
    keyed by the name workflows use in `runs-on`. Empty installs nothing.
    Needs `github_runner_token` or `github_runner_app`. Use them for private
    repositories only, and keep pipelines that manage this cluster on
    GitHub-hosted runners.
  EOS
}

variable "github_runner_token" {
  type        = string
  default     = null
  sensitive   = true
  description = "Fine-grained GitHub token with Administration read/write on the runner repositories."
}

variable "github_runner_app" {
  type = object({
    app_id          = string
    installation_id = string
    private_key     = string
  })
  default     = null
  sensitive   = true
  description = "GitHub App credentials for the runners, preferred over `github_runner_token`."
}

variable "github_runner_image_cache" {
  type = object({
    enabled       = optional(bool, false)
    size          = optional(string, "20Gi")
    storage_class = optional(string)
    image         = optional(string, "registry:2.8.3")
    ttl           = optional(string, "168h")
  })
  default     = {}
  description = <<-EOS
    Pull-through Docker Hub cache for the self-hosted runners
    (modules/github_runners `image_cache`): a registry in proxy mode on a
    block-storage volume, used as each runner's Docker registry mirror.
    Uses the Docker Hub credentials above for upstream pulls when set.
  EOS
}

variable "github_runner_toolchain_cache" {
  type = object({
    enabled   = optional(bool, false)
    host_path = optional(string, "/var/cache/github-runners")
  })
  default     = {}
  description = <<-EOS
    Per-node toolchain cache for the self-hosted runners
    (modules/github_runners `toolchain_cache`): a hostPath directory holding
    uv's package cache and Python installs, Playwright browsers, npm's cache
    and the Actions tool cache, so jobs stop re-downloading them. Jobs can
    write to it; use it only for trusted (private) repositories.
  EOS
}

variable "cloud_firewall_extra_inbound_rules" {
  type = list(object({
    label       = string
    action      = string
    description = optional(string)
    protocol    = string
    ports       = optional(string)
    addresses = object({
      ipv4 = optional(list(string))
      ipv6 = optional(list(string))
    })
  }))
  default     = []
  description = "Inbound rules appended to the cloud-firewall-controller's defaults on every node. For traffic that can't go through a NodeBalancer, such as a TURN relay that must see real peer addresses. Ignored unless `cloud_firewall_enabled`. Most clusters need none."
}

variable "external_dns_extra_sources" {
  type        = list(string)
  default     = []
  description = "external-dns `--source` values added to the ones `gateway_enabled` picks, e.g. `[\"service\"]` to publish a hostNetwork workload's headless Service (annotate it with `external-dns.alpha.kubernetes.io/hostname` and `external-dns.alpha.kubernetes.io/endpoints-type: NodeExternalIP`). Only annotated objects are published."
}
