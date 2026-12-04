# Bonus (IaC): provision the local kind cluster declaratively.
# Free, local, reproducible - no cloud account needed.
#
#   cd terraform
#   terraform init
#   terraform apply        # creates kind cluster "shortly" + writes kubeconfig context
#   terraform destroy      # removes it
#
# Works identically with OpenTofu (`tofu init && tofu apply`).

terraform {
  required_version = ">= 1.6.0"
  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "~> 0.13.0"
    }
  }
}

provider "kind" {}

variable "cluster_name" {
  description = "Name of the kind cluster"
  type        = string
  default     = "shortly"
}

variable "node_image" {
  description = "kindest/node image, pinned by digest (kind v0.33.0 default, Kubernetes v1.37.0)"
  type        = string
  default     = "kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5"
}

variable "host_port" {
  description = "Host port mapped to the app NodePort (30080)"
  type        = number
  default     = 8080
}

resource "kind_cluster" "this" {
  name           = var.cluster_name
  node_image     = var.node_image
  wait_for_ready = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"

      extra_port_mappings {
        container_port = 30080
        host_port      = var.host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }
    }
  }
}

output "kube_context" {
  description = "kubectl context for the new cluster"
  value       = kind_cluster.this.context_name
}

output "endpoint" {
  value = kind_cluster.this.endpoint
}

output "app_url" {
  value = "http://localhost:${var.host_port}"
}
