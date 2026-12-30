# One task inside the cluster: namespace, quota, network wall, the Pod's AWS
# identity, the data disk, JupyterHub and its path on the shared ALB.
locals {
  namespace  = "sbx-${var.task_name}"
  platform   = data.terraform_remote_state.platform.outputs
  base       = data.terraform_remote_state.base.outputs
  image      = strcontains(var.image, "/") ? var.image : "${local.platform.ecr_repository_url}:${var.image}"
  base_path  = "/${var.task_name}"
  labels     = { app = "jupyter", task = var.task_name }
  hub_config = templatefile("${path.module}/templates/jupyterhub_config.py.tftpl", {
    task         = var.task_name
    members_json = jsonencode(var.members)
  })
}

resource "kubernetes_namespace_v1" "task" {
  metadata {
    name   = local.namespace
    labels = { task = var.task_name, "app.kubernetes.io/managed-by" = "terraform" }
  }
}

# Ceiling of the namespace: the Hub Pod with every member's notebook inside it.
resource "kubernetes_resource_quota_v1" "task" {
  metadata {
    name      = "task-quota"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
  }
  spec {
    hard = {
      "limits.cpu"             = tostring(var.cpu)
      "limits.memory"          = "${var.memory_gib}Gi"
      "persistentvolumeclaims" = "2"
      "pods"                   = "4"
    }
  }
}

# Pods take VPC addresses, so "from the VPC" covers the ALB. Only the Hub port is
# open; nothing else in the namespace is reachable from other tasks.
resource "kubernetes_network_policy_v1" "task" {
  metadata {
    name      = "hub-port-only"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        ip_block {
          cidr = data.terraform_remote_state.network.outputs.vpc_cidr
        }
      }
      ports {
        port     = "8000"
        protocol = "TCP"
      }
    }
    ingress {
      from {
        pod_selector {}
      }
    }
  }
}

resource "kubernetes_service_account_v1" "jupyter" {
  metadata {
    name      = "ksa-jupyter-${var.task_name}"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
  }
}

# "This service account of this namespace is the task role" (10-base). The Pod
# gets short-lived credentials of that role only; no key is stored anywhere.
resource "aws_eks_pod_identity_association" "jupyter" {
  cluster_name    = data.aws_eks_cluster.main.name
  namespace       = kubernetes_namespace_v1.task.metadata[0].name
  service_account = kubernetes_service_account_v1.jupyter.metadata[0].name
  role_arn        = local.base.role_arn
}

resource "kubernetes_persistent_volume_claim_v1" "data" {
  metadata {
    name      = "pvc-jupyter-data"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
  }
  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = local.platform.storage_class
    resources {
      requests = { storage = "${var.disk_gib}Gi" }
    }
  }
  wait_until_bound = false # the volume is made when the Pod is first scheduled
}

resource "random_password" "login" {
  length  = 20
  special = false
}

resource "kubernetes_secret_v1" "login" {
  metadata {
    name      = "hub-login"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
  }
  data = { password = random_password.login.result }
}

resource "kubernetes_config_map_v1" "hub" {
  metadata {
    name      = "hub-config"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
  }
  data = { "jupyterhub_config.py" = local.hub_config }
}

resource "kubernetes_deployment_v1" "jupyter" {
  metadata {
    name      = "jupyter"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
    labels    = local.labels
  }
  wait_for_rollout = false

  spec {
    replicas = var.running ? 1 : 0
    strategy {
      type = "Recreate" # the disk attaches to one Pod at a time
    }
    selector {
      match_labels = local.labels
    }
    template {
      metadata {
        labels = local.labels
        annotations = {
          # A changed Hub config or member list restarts the Pod.
          "sbx/config-sha" = sha256(local.hub_config)
        }
      }
      spec {
        service_account_name             = kubernetes_service_account_v1.jupyter.metadata[0].name
        termination_grace_period_seconds = 60

        container {
          name    = "jupyter"
          image   = local.image
          command = ["jupyterhub", "-f", "/etc/jupyterhub/jupyterhub_config.py"]

          port {
            container_port = 8000
          }
          env {
            name = "HUB_LOGIN_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.login.metadata[0].name
                key  = "password"
              }
            }
          }
          env {
            name  = "TASK_NAME"
            value = var.task_name
          }
          env {
            name  = "TASK_BUCKET"
            value = local.base.bucket_name
          }
          env {
            name  = "SHARED_BUCKETS"
            value = join(",", local.base.shared_read_buckets)
          }
          env {
            name  = "AWS_DEFAULT_REGION"
            value = var.region
          }

          resources {
            requests = { cpu = tostring(var.cpu), memory = "${var.memory_gib}Gi" }
            limits   = { cpu = tostring(var.cpu), memory = "${var.memory_gib}Gi" }
          }

          readiness_probe {
            http_get {
              path = "${local.base_path}/hub/health"
              port = 8000
            }
            initial_delay_seconds = 10
            period_seconds        = 10
          }
          liveness_probe {
            http_get {
              path = "${local.base_path}/hub/health"
              port = 8000
            }
            initial_delay_seconds = 60
            period_seconds        = 30
            failure_threshold     = 5
          }

          volume_mount {
            name       = "data"
            mount_path = "/home/jupyter"
          }
          volume_mount {
            name       = "hub-config"
            mount_path = "/etc/jupyterhub"
            read_only  = true
          }
        }

        volume {
          name = "data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.data.metadata[0].name
          }
        }
        volume {
          name = "hub-config"
          config_map {
            name = kubernetes_config_map_v1.hub.metadata[0].name
          }
        }
      }
    }
  }

  depends_on = [aws_eks_pod_identity_association.jupyter, kubernetes_resource_quota_v1.task]
}

resource "kubernetes_service_v1" "jupyter" {
  metadata {
    name      = "jupyter"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
    labels    = local.labels
  }
  spec {
    selector = local.labels
    port {
      name        = "hub"
      port        = 8000
      target_port = 8000
    }
  }
}

# One path rule on the shared ALB (ingress group of 30-platform).
resource "kubernetes_ingress_v1" "jupyter" {
  metadata {
    name      = "jupyter"
    namespace = kubernetes_namespace_v1.task.metadata[0].name
    annotations = merge({
      "alb.ingress.kubernetes.io/group.name"       = local.platform.ingress_group
      "alb.ingress.kubernetes.io/group.order"      = "100"
      "alb.ingress.kubernetes.io/scheme"           = local.platform.ingress_scheme
      "alb.ingress.kubernetes.io/target-type"      = "ip"
      "alb.ingress.kubernetes.io/listen-ports"     = local.platform.ingress_listen_ports
      "alb.ingress.kubernetes.io/backend-protocol" = "HTTP"
      "alb.ingress.kubernetes.io/healthcheck-path" = "${local.base_path}/hub/health"
      "alb.ingress.kubernetes.io/success-codes"    = "200"
      }, local.platform.certificate_arn == "" ? {} : {
      "alb.ingress.kubernetes.io/certificate-arn" = local.platform.certificate_arn
    })
  }
  spec {
    ingress_class_name = "alb"
    rule {
      http {
        path {
          path      = local.base_path
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service_v1.jupyter.metadata[0].name
              port {
                number = 8000
              }
            }
          }
        }
      }
    }
  }
}

output "namespace" { value = local.namespace }
output "url" { value = "${local.platform.access_scheme}://${local.platform.alb_dns_name}${local.base_path}/" }
output "members" { value = var.members }
output "image" { value = local.image }
output "running" { value = var.running }
output "login_password" {
  value     = random_password.login.result
  sensitive = true
}
