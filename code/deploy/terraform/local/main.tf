provider "helm" {
  kubernetes = {
    config_path    = pathexpand(var.kubeconfig_path)
    config_context = var.kube_context
  }

  # Keep chart repositories local to this module, independent of the user's helm setup.
  repository_config_path = "${path.module}/.helm/repositories.yaml"
  repository_cache       = "${path.module}/.helm/cache"
}

resource "random_password" "db" {
  length  = 24
  special = false
}

resource "random_password" "jwt" {
  length  = 48
  special = false
}

resource "helm_release" "ingress_nginx" {
  name             = "ingress-nginx"
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  version          = var.ingress_nginx_chart_version
  namespace        = "ingress-nginx"
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [yamlencode({
    controller = {
      replicaCount = 1
      # Production sits behind a cloud load balancer that sets X-Forwarded-For.
      config = {
        "use-forwarded-headers"      = "true"
        "compute-full-forwarded-for" = "true"
      }
      resources = {
        requests = { cpu = "100m", memory = "128Mi" }
        limits   = { cpu = "1", memory = "512Mi" }
      }
      # Expose ingress-nginx Prometheus metrics on port 10254 for automatic pod discovery.
      metrics = {
        enabled = true
      }
      podAnnotations = {
        "prometheus.io/scrape" = "true"
        "prometheus.io/port"   = "10254"
        "prometheus.io/path"   = "/metrics"
      }
      admissionWebhooks = { enabled = false }
    }
  })]
}

locals {
  chart_dir = "${path.module}/../../helm/citymap"
  # Local chart edits do not change the chart version; hash the files so they are rolled out.
  chart_checksum = sha1(join("", [for f in sort(fileset(local.chart_dir, "**")) : filesha1("${local.chart_dir}/${f}")]))

  observability_chart_dir = "${path.module}/../../helm/observability"
  # Hash the local observability chart so template changes trigger a Helm upgrade.
  observability_checksum  = sha1(join("", [for f in sort(fileset(local.observability_chart_dir, "**")) : filesha1("${local.observability_chart_dir}/${f}")]))
}

resource "helm_release" "citymap" {
  name             = "citymap"
  chart            = local.chart_dir
  namespace        = var.namespace
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [yamlencode({
    chartChecksum = local.chart_checksum
    martin        = { config = file("${path.module}/../../../tiles/config.yaml") }
  })]

  set_sensitive = [
    { name = "secrets.dbPassword", value = random_password.db.result },
    { name = "secrets.jwtSecret", value = random_password.jwt.result },
  ]

  depends_on = [helm_release.ingress_nginx]
}

# Self-hosted, open-source Prometheus + Grafana stack (no external SaaS, per CONSTRAINTS.md).
# Alert rules and Grafana dashboard JSON are read directly from code/observability/ as the single source of truth.
resource "helm_release" "observability" {
  name             = "observability"
  chart            = local.observability_chart_dir
  namespace        = "monitoring"
  create_namespace = true
  wait             = true
  timeout          = 300

  values = [yamlencode({
    chartChecksum = local.observability_checksum
    alertsYaml    = file("${path.module}/../../../observability/alerts/citymap-alerts.yaml")
    dashboardJson = file("${path.module}/../../../observability/dashboards/citymap-overview.json")
  })]

  depends_on = [helm_release.ingress_nginx, helm_release.citymap]
}
