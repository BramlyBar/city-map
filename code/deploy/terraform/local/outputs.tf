output "namespace" {
  value = helm_release.citymap.namespace
}

output "api_url" {
  value = "http://localhost:8080/api"
}

output "tiles_url" {
  value = "http://localhost:8080/tiles"
}

output "grafana_url" {
  description = "Local Grafana UI URL (opens directly on CityMap Reliability Overview)."
  value       = "http://localhost:8080/grafana"
}

output "prometheus_url" {
  description = "Local Prometheus UI URL (targets, PromQL explorer, and alert rules)."
  value       = "http://localhost:8080/prometheus"
}
