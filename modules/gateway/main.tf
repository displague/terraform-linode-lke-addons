# Envoy Gateway (Gateway API) — the cluster's single entrypoint.
#
# One Gateway with:
#   - http/80        → redirect to https
#   - https/443      → one listener per hostname in var.http_routes, TLS
#                      terminated at Envoy with a cert-manager cert
#   - tcp/<tcp_port> → raw TCP passthrough for var.tcp_routes (Minecraft)
#   - tcp-<port>     → one more TCP listener per distinct listener_port in
#                      var.tcp_routes (e.g. SMTP on 25)
#
# One Gateway == one Envoy Deployment == one LoadBalancer Service == one
# Linode NodeBalancer. That is the whole point: ingress-nginx + a separate
# mc-router LoadBalancer cost two NBs; this costs one.
#
# Client IPs (var.proxy_protocol). A Linode NodeBalancer is an L4 proxy, so
# client IPs only survive via PROXY protocol. PROXY protocol used to force a
# hairpin-proxy workaround: in-cluster clients that resolve a public hostname
# get short-circuited by kube-proxy straight to Envoy, skipping the NB that
# adds the header (ccm-linode doesn't report ipMode: Proxy yet). Envoy can
# now accept the header as optional, so short-circuited connections work
# without it while NB traffic carries the real client IP into
# X-Forwarded-For. Optional headers are only trustworthy when nothing but
# NodeBalancers can reach the NodePorts: enable modules/cloud_firewall.

resource "helm_release" "envoy_gateway" {
  name             = "envoy-gateway"
  repository       = "oci://docker.io/envoyproxy"
  chart            = "gateway-helm"
  version          = var.chart_version
  namespace        = "envoy-gateway-system"
  create_namespace = true
  # The chart installs Gateway API CRDs (experimental channel) + its own.
  # Helm won't upgrade CRDs in-place later; see README for the bump recipe.
}

resource "kubernetes_namespace" "gateway" {
  metadata { name = var.namespace }
}

locals {
  gw_ns = kubernetes_namespace.gateway.metadata[0].name

  # Listener names must be DNS-label-ish and unique; derive from hostname.
  https_listeners = {
    for r in var.http_routes : r.hostname => {
      name   = "https-${replace(r.hostname, ".", "-")}"
      secret = "${r.hostname}-tls"
    }
  }

  # Each TCP route's listener: the shared "tcp" one on var.tcp_port, or its
  # own on listener_port.
  tcp_listener = {
    for r in var.tcp_routes : "${r.namespace}-${r.service}" => (
      r.listener_port == null || r.listener_port == var.tcp_port ? "tcp" : "tcp-${r.listener_port}"
    )
  }
  tcp_listener_ports = {
    for name in distinct(values(local.tcp_listener)) :
    name => name == "tcp" ? var.tcp_port : tonumber(trimprefix(name, "tcp-"))
  }

  service_annotations = merge(
    {
      # Disposable NB: external-dns keeps DNS in sync, certs live in-cluster.
      "service.beta.kubernetes.io/linode-loadbalancer-preserve" = "false"
    },
    var.proxy_protocol == "on" ? {
      # Every NB port prepends a PROXY v2 header (Envoy strips it, so TCP
      # backends such as mc-router see plain TCP).
      "service.beta.kubernetes.io/linode-loadbalancer-default-proxy-protocol" = "v2"
    } : {},
    var.ipv6_ingress ? {
      "service.beta.kubernetes.io/linode-loadbalancer-enable-ipv6-ingress" = "true"
    } : {},
  )
}

resource "kubectl_manifest" "gatewayclass" {
  depends_on        = [helm_release.envoy_gateway]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "GatewayClass"
    metadata   = { name = "eg" }
    spec       = { controllerName = "gateway.envoyproxy.io/gatewayclass-controller" }
  })
}

# Data-plane customisation: annotations on the generated LoadBalancer Service.
resource "kubectl_manifest" "envoyproxy" {
  depends_on        = [helm_release.envoy_gateway]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.envoyproxy.io/v1alpha1"
    kind       = "EnvoyProxy"
    metadata   = { name = var.gateway_name, namespace = local.gw_ns }
    spec = {
      provider = {
        type = "Kubernetes"
        kubernetes = {
          envoyService = {
            type                  = "LoadBalancer"
            externalTrafficPolicy = var.external_traffic_policy
            annotations           = local.service_annotations
          }
          envoyDeployment = {
            replicas = var.replicas
            pod = {
              # Spread replicas across nodes when possible; don't block
              # scheduling when the pool is a single node.
              affinity = {
                podAntiAffinity = {
                  preferredDuringSchedulingIgnoredDuringExecution = [{
                    weight = 100
                    podAffinityTerm = {
                      topologyKey = "kubernetes.io/hostname"
                      labelSelector = {
                        matchLabels = { "gateway.envoyproxy.io/owning-gateway-name" = var.gateway_name }
                      }
                    }
                  }]
                }
              }
            }
          }
        }
      }
      # Envoy Gateway's default JSON access log, except that the path is
      # logged without its query string: query strings can carry short-lived
      # credentials (signed URLs) that don't belong in logs.
      telemetry = var.access_log_strip_query ? {
        accessLog = {
          settings = [{
            format = {
              type = "JSON"
              json = {
                start_time                        = "%START_TIME%"
                method                            = "%REQ(:METHOD)%"
                "x-envoy-origin-path"             = "%REQ_WITHOUT_QUERY(X-ENVOY-ORIGINAL-PATH?:PATH)%"
                protocol                          = "%PROTOCOL%"
                response_code                     = "%RESPONSE_CODE%"
                response_flags                    = "%RESPONSE_FLAGS%"
                response_code_details             = "%RESPONSE_CODE_DETAILS%"
                connection_termination_details    = "%CONNECTION_TERMINATION_DETAILS%"
                upstream_transport_failure_reason = "%UPSTREAM_TRANSPORT_FAILURE_REASON%"
                bytes_received                    = "%BYTES_RECEIVED%"
                bytes_sent                        = "%BYTES_SENT%"
                duration                          = "%DURATION%"
                "x-envoy-upstream-service-time"   = "%RESP(X-ENVOY-UPSTREAM-SERVICE-TIME)%"
                "x-forwarded-for"                 = "%REQ(X-FORWARDED-FOR)%"
                "user-agent"                      = "%REQ(USER-AGENT)%"
                "x-request-id"                    = "%REQ(X-REQUEST-ID)%"
                ":authority"                      = "%REQ(:AUTHORITY)%"
                upstream_host                     = "%UPSTREAM_HOST%"
                upstream_cluster                  = "%UPSTREAM_CLUSTER%"
                upstream_local_address            = "%UPSTREAM_LOCAL_ADDRESS%"
                downstream_local_address          = "%DOWNSTREAM_LOCAL_ADDRESS%"
                downstream_remote_address         = "%DOWNSTREAM_REMOTE_ADDRESS%"
                requested_server_name             = "%REQUESTED_SERVER_NAME%"
                route_name                        = "%ROUTE_NAME%"
              }
            }
            sinks = [{ type = "File", file = { path = "/dev/stdout" } }]
          }]
        }
      } : null
    }
  })
}

# Accept PROXY protocol on every listener, as optional: connections from the
# NodeBalancer carry it, in-cluster hairpinned ones don't. Applied before the
# NB starts sending headers ("accept" first, then "on").
resource "kubectl_manifest" "client_traffic_policy" {
  # One ClientTrafficPolicy per Gateway (Envoy Gateway applies only one to a
  # given target), so PROXY protocol and TLS settings share it. The name is
  # kept from when it only carried PROXY protocol, so an upgrade edits the
  # existing object instead of replacing it.
  count             = (var.proxy_protocol == "off" && length(var.tls_ecdh_curves) == 0) ? 0 : 1
  depends_on        = [kubectl_manifest.gateway]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.envoyproxy.io/v1alpha1"
    kind       = "ClientTrafficPolicy"
    metadata   = { name = "${var.gateway_name}-proxy-protocol", namespace = local.gw_ns }
    # Each optional block is a zero- or one-element list, so the objects
    # never meet in a conditional (Terraform can't unify objects with
    # different attributes).
    spec = merge(concat(
      [{
        targetRefs = [{
          group = "gateway.networking.k8s.io"
          kind  = "Gateway"
          name  = var.gateway_name
        }]
      }],
      [for _ in [1] : { proxyProtocol = { optional = true } } if var.proxy_protocol != "off"],
      [for _ in [1] : { tls = { ecdhCurves = var.tls_ecdh_curves } } if length(var.tls_ecdh_curves) > 0],
    )...)
  })
}

resource "kubectl_manifest" "gateway" {
  depends_on        = [kubectl_manifest.gatewayclass, kubectl_manifest.envoyproxy]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = var.gateway_name
      namespace = local.gw_ns
      annotations = {
        # cert-manager gateway-shim: one Certificate per HTTPS listener,
        # written to that listener's certificateRefs secret.
        "cert-manager.io/cluster-issuer" = var.cluster_issuer
      }
    }
    spec = {
      gatewayClassName = "eg"
      infrastructure = {
        parametersRef = {
          group = "gateway.envoyproxy.io"
          kind  = "EnvoyProxy"
          name  = var.gateway_name
        }
      }
      listeners = concat(
        [{
          name          = "http"
          protocol      = "HTTP"
          port          = 80
          allowedRoutes = { namespaces = { from = "All" } }
        }],
        [for host, l in local.https_listeners : {
          name          = l.name
          protocol      = "HTTPS"
          port          = 443
          hostname      = host
          allowedRoutes = { namespaces = { from = "All" } }
          tls = {
            mode            = "Terminate"
            certificateRefs = [{ kind = "Secret", name = l.secret }]
          }
        }],
        [for name, port in local.tcp_listener_ports : {
          name     = name
          protocol = "TCP"
          port     = port
          allowedRoutes = {
            namespaces = { from = "All" }
            kinds      = [{ kind = "TCPRoute" }]
          }
        }],
      )
    }
  })
}

# http/80 → https redirect for everything.
resource "kubectl_manifest" "http_redirect" {
  depends_on        = [kubectl_manifest.gateway]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "HTTPRoute"
    metadata   = { name = "${var.gateway_name}-https-redirect", namespace = local.gw_ns }
    spec = {
      parentRefs = [{ name = var.gateway_name, sectionName = "http" }]
      rules = [{
        filters = [{
          type            = "RequestRedirect"
          requestRedirect = { scheme = "https", statusCode = 301 }
        }]
      }]
    }
  })
}

resource "kubectl_manifest" "http_route" {
  for_each          = { for r in var.http_routes : r.hostname => r }
  depends_on        = [kubectl_manifest.gateway]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "HTTPRoute"
    metadata   = { name = replace(each.key, ".", "-"), namespace = each.value.namespace }
    spec = {
      parentRefs = [{
        name        = var.gateway_name
        namespace   = local.gw_ns
        sectionName = local.https_listeners[each.key].name
      }]
      hostnames = [each.key]
      # With path_prefixes, only those paths reach the service; the Gateway
      # answers 404 for everything else on this hostname.
      rules = [merge(
        {
          backendRefs = [{ name = each.value.service, port = each.value.port }]
          timeouts    = { request = each.value.request_timeout }
        },
        length(each.value.path_prefixes) > 0 ? {
          matches = [for prefix in each.value.path_prefixes : { path = { type = "PathPrefix", value = prefix } }]
        } : {}
      )]
    }
  })
}

resource "kubectl_manifest" "tcp_route" {
  for_each          = { for r in var.tcp_routes : "${r.namespace}-${r.service}" => r }
  depends_on        = [kubectl_manifest.gateway]
  server_side_apply = true

  lifecycle {
    precondition {
      # Envoy can't tell raw TCP routes apart, so a listener takes one route.
      condition     = length(distinct(values(local.tcp_listener))) == length(var.tcp_routes)
      error_message = "Each TCP listener carries one route: give every tcp_routes entry its own listener_port (one may use tcp_port)."
    }
  }
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1alpha2"
    kind       = "TCPRoute"
    metadata = {
      name      = each.value.service
      namespace = each.value.namespace
      annotations = {
        # TCPRoute has no hostnames field; external-dns's gateway-tcproute
        # source reads them from this annotation and publishes them against
        # the Gateway's address.
        "external-dns.alpha.kubernetes.io/hostname" = join(",", each.value.hostnames)
      }
    }
    spec = {
      parentRefs = [{ name = var.gateway_name, namespace = local.gw_ns, sectionName = local.tcp_listener[each.key] }]
      rules      = [{ backendRefs = [{ name = each.value.service, port = each.value.port }] }]
    }
  })
}

# Envoy terminates the NodeBalancer's PROXY header, so a TCP backend only
# learns the client address if Envoy sends a fresh one upstream.
resource "kubectl_manifest" "tcp_route_proxy_protocol" {
  for_each          = { for r in var.tcp_routes : "${r.namespace}-${r.service}" => r if r.proxy_protocol }
  depends_on        = [kubectl_manifest.tcp_route]
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "gateway.envoyproxy.io/v1alpha1"
    kind       = "BackendTrafficPolicy"
    metadata   = { name = "${each.value.service}-proxy-protocol", namespace = each.value.namespace }
    spec = {
      targetRefs = [{
        group = "gateway.networking.k8s.io"
        kind  = "TCPRoute"
        name  = each.value.service
      }]
      proxyProtocol = { version = "V2" }
    }
  })
}

# Optional smoke-test app (traefik/whoami echoes the request it received).
resource "kubectl_manifest" "example_deployment" {
  count             = var.example_host != "" ? 1 : 0
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "apps/v1"
    kind       = "Deployment"
    metadata   = { name = "example", namespace = local.gw_ns, labels = { app = "example" } }
    spec = {
      replicas = 1
      selector = { matchLabels = { app = "example" } }
      template = {
        metadata = { labels = { app = "example" } }
        spec = {
          containers = [{
            name  = "whoami"
            image = "traefik/whoami:v1.11.0"
            ports = [{ containerPort = 80, name = "http" }]
          }]
        }
      }
    }
  })
}

resource "kubectl_manifest" "example_service" {
  count             = var.example_host != "" ? 1 : 0
  server_side_apply = true
  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "Service"
    metadata   = { name = "example", namespace = local.gw_ns }
    spec = {
      selector = { app = "example" }
      ports    = [{ name = "http", port = 80, targetPort = "http" }]
    }
  })
}
