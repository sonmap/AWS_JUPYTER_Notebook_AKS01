# What every task shares: image repository, shared data bucket, the load balancer
# controller with one shared ALB, and the storage class of the task disks.
data "aws_caller_identity" "current" {}

locals {
  network      = data.terraform_remote_state.network.outputs
  cluster_name = data.terraform_remote_state.eks.outputs.cluster_name
  account_id   = data.aws_caller_identity.current.account_id
  ingress_group = "${var.prefix}-shared"
  listen_ports  = var.certificate_arn == "" ? jsonencode([{ HTTP = 80 }]) : jsonencode([{ HTTPS = 443 }])
}

# ------------------------------------------------------------------ images
resource "aws_ecr_repository" "jupyter" {
  name                 = "${var.prefix}/jupyter"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "jupyter" {
  repository = aws_ecr_repository.jupyter.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep the newest ${var.image_keep_count} images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = var.image_keep_count }
      action       = { type = "expire" }
    }]
  })
}

# ------------------------------------------------------------------ shared data
# Data every task may read (granted per task in its request: shared_read_buckets).
resource "aws_s3_bucket" "shared" {
  bucket = "${var.prefix}-shared-data-${local.account_id}"
}

resource "aws_s3_bucket_public_access_block" "shared" {
  bucket                  = aws_s3_bucket.shared.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "shared" {
  bucket = aws_s3_bucket.shared.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "shared" {
  bucket = aws_s3_bucket.shared.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ------------------------------------------------------------------ load balancer controller
# Permissions of the controller. WAF and Shield are switched off in the chart
# values below, so their actions are left out.
data "aws_iam_policy_document" "lb_controller" {
  statement {
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values   = ["elasticloadbalancing.amazonaws.com"]
    }
  }
  statement {
    actions = [
      "ec2:Describe*", "ec2:GetCoipPoolUsage", "ec2:GetSecurityGroupsForVpc",
      "elasticloadbalancing:*",
      "acm:ListCertificates", "acm:DescribeCertificate",
      "iam:ListServerCertificates", "iam:GetServerCertificate",
      "cognito-idp:DescribeUserPoolClient",
    ]
    resources = ["*"]
  }
  statement {
    actions = [
      "ec2:CreateSecurityGroup", "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroupIngress", "ec2:RevokeSecurityGroupIngress",
      "ec2:CreateTags", "ec2:DeleteTags",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role" "lb_controller" {
  name               = "role-${var.prefix}-lb-controller"
  assume_role_policy = data.terraform_remote_state.eks.outputs.pod_identity_trust_json
}

resource "aws_iam_role_policy" "lb_controller" {
  name   = "lb-controller"
  role   = aws_iam_role.lb_controller.id
  policy = data.aws_iam_policy_document.lb_controller.json
}

resource "aws_eks_pod_identity_association" "lb_controller" {
  cluster_name    = local.cluster_name
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller"
  role_arn        = aws_iam_role.lb_controller.arn
}

resource "helm_release" "lb_controller" {
  name       = "aws-load-balancer-controller"
  namespace  = "kube-system"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = var.lb_controller_chart_version
  wait       = true
  timeout    = 600

  values = [yamlencode({
    clusterName  = local.cluster_name
    region       = var.region
    vpcId        = local.network.vpc_id
    enableWaf    = false
    enableWafv2  = false
    enableShield = false
    serviceAccount = { create = true, name = "aws-load-balancer-controller" }
  })]

  depends_on = [aws_eks_pod_identity_association.lb_controller, aws_iam_role_policy.lb_controller]
}

# ------------------------------------------------------------------ shared ALB
resource "kubernetes_namespace_v1" "system" {
  metadata {
    name   = "sbx-system"
    labels = { "app.kubernetes.io/managed-by" = "terraform" }
  }
}

# The ALB belongs to the ingress group; this Ingress keeps it alive with no task
# at all and answers unknown paths. Each task adds its own Ingress to the group
# (02.deploy/20-workload), which becomes one path rule of the same ALB.
resource "kubernetes_ingress_v1" "default" {
  metadata {
    name      = "shared-default"
    namespace = kubernetes_namespace_v1.system.metadata[0].name
    annotations = merge({
      "alb.ingress.kubernetes.io/group.name"   = local.ingress_group
      "alb.ingress.kubernetes.io/group.order"  = "1000"
      "alb.ingress.kubernetes.io/scheme"       = var.alb_internal ? "internal" : "internet-facing"
      "alb.ingress.kubernetes.io/target-type"  = "ip"
      "alb.ingress.kubernetes.io/listen-ports" = local.listen_ports
      # Notebook kernels are WebSocket connections that stay quiet for long.
      "alb.ingress.kubernetes.io/load-balancer-attributes" = "idle_timeout.timeout_seconds=3600"
      "alb.ingress.kubernetes.io/actions.default-404" = jsonencode({
        type                = "fixed-response"
        fixedResponseConfig = { contentType = "text/plain", statusCode = "404", messageBody = "no such task" }
      })
      }, var.certificate_arn == "" ? {} : {
      "alb.ingress.kubernetes.io/certificate-arn" = var.certificate_arn
    })
  }
  spec {
    ingress_class_name = "alb"
    default_backend {
      service {
        name = "default-404"
        port {
          name = "use-annotation"
        }
      }
    }
  }
  wait_for_load_balancer = true
  depends_on             = [helm_release.lb_controller]
}

# ------------------------------------------------------------------ task disks
# Retain: deleting a task's claim (or the task) keeps the EBS volume and its data.
resource "kubernetes_storage_class_v1" "task" {
  metadata {
    name = "sbx-gp3"
  }
  storage_provisioner    = "ebs.csi.aws.com"
  reclaim_policy         = "Retain"
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = true
  parameters = {
    type      = "gp3"
    encrypted = "true"
    "tagSpecification_1" = "platform=${var.prefix}"
  }
}

output "ecr_repository_url" { value = aws_ecr_repository.jupyter.repository_url }
output "shared_data_bucket" { value = aws_s3_bucket.shared.bucket }
output "ingress_group" { value = local.ingress_group }
output "ingress_scheme" { value = var.alb_internal ? "internal" : "internet-facing" }
output "ingress_listen_ports" { value = local.listen_ports }
output "certificate_arn" { value = var.certificate_arn }
output "storage_class" { value = kubernetes_storage_class_v1.task.metadata[0].name }
output "alb_dns_name" {
  value = try(kubernetes_ingress_v1.default.status[0].load_balancer[0].ingress[0].hostname, "")
}
output "access_scheme" { value = var.certificate_arn == "" ? "http" : "https" }
