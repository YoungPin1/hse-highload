terraform {
  required_providers {
    helm = { source = "hashicorp/helm" }
  }
}

variable "replicas" { type = number }
variable "monitoring" { type = string }
variable "app_subnet" {
  type    = string
  default = null
}

locals {
  repo    = "https://blob.istio.io/istio-release/charts"
  version = "1.32.1"
  istio = yamlencode({
    replicaCount = var.replicas
    resources = {
      requests = var.replicas == 1 ? { cpu = "250m", memory = "256Mi" } : { cpu = "300m", memory = "320Mi" }
    }
  })
}

resource "helm_release" "base" {
  name             = "istio-base"
  repository       = local.repo
  chart            = "base"
  version          = local.version
  namespace        = "istio-system"
  create_namespace = true
}

resource "helm_release" "istiod" {
  name       = "istiod"
  repository = local.repo
  chart      = "istiod"
  version    = local.version
  namespace  = "istio-system"
  values     = [file("${path.module}/istiod.yaml"), local.istio]
  depends_on = [helm_release.base]
}

resource "helm_release" "gateway" {
  name       = "istio-ingressgateway"
  repository = local.repo
  chart      = "gateway"
  version    = local.version
  namespace  = "istio-system"

  values = [file("${path.module}/gateway.yaml"), local.istio, yamlencode({
    service = {
      annotations = var.app_subnet == null ? {} : {
        "service.beta.kubernetes.io/openstack-internal-load-balancer" = "true"
      }
      loadBalancerSourceRanges = var.app_subnet == null ? ["0.0.0.0/0"] : [var.app_subnet]
    }
  })]

  depends_on = [helm_release.istiod]
}

resource "helm_release" "monitoring" {
  name             = "monitoring"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = "96.2.1"
  namespace        = "monitoring"
  create_namespace = true
  values           = [var.monitoring]
}
