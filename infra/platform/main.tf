terraform {
  backend "s3" {
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
  }

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "3.1.1"
    }
  }
}

variable "app_context" { type = string }
variable "gpu_context" { type = string }
variable "app_subnet" { type = string }
variable "replicas" { type = number }
variable "monitoring_values" { type = string }

locals {
  kubeconfig = pathexpand("~/.kube/config")
  monitoring = file("${path.module}/${var.monitoring_values}")
}

provider "helm" {
  kubernetes = {
    config_path    = local.kubeconfig
    config_context = var.app_context
  }
}

provider "helm" {
  alias = "gpu"
  kubernetes = {
    config_path    = local.kubeconfig
    config_context = var.gpu_context
  }
}

module "app" {
  source = "./cluster"

  replicas   = var.replicas
  monitoring = local.monitoring
}

module "gpu" {
  source    = "./cluster"
  providers = { helm = helm.gpu }

  replicas   = var.replicas
  monitoring = local.monitoring
  app_subnet = var.app_subnet
}
