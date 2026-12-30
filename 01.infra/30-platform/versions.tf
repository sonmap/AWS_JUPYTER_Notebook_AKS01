terraform {
  required_version = ">= 1.10.0, < 2.0.0"
  backend "s3" {}
  required_providers {
    aws        = { source = "hashicorp/aws", version = "~> 5.80" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.35" }
    helm       = { source = "hashicorp/helm", version = "~> 2.17" }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { platform = var.prefix, managed-by = "terraform", stage = "30-platform" }
  }
}

data "terraform_remote_state" "network" {
  backend = "s3"
  config  = { bucket = var.state_bucket, key = "infra/network.tfstate", region = var.region }
}

data "terraform_remote_state" "eks" {
  backend = "s3"
  config  = { bucket = var.state_bucket, key = "infra/eks.tfstate", region = var.region }
}

data "aws_eks_cluster" "main" {
  name = data.terraform_remote_state.eks.outputs.cluster_name
}

locals {
  # Short-lived token from the caller's AWS identity (Jenkins role): no kubeconfig file.
  eks_exec_args = ["eks", "get-token", "--cluster-name", data.aws_eks_cluster.main.name, "--region", var.region]
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.main.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.main.certificate_authority[0].data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = local.eks_exec_args
  }
}

provider "helm" {
  kubernetes {
    host                   = data.aws_eks_cluster.main.endpoint
    cluster_ca_certificate = base64decode(data.aws_eks_cluster.main.certificate_authority[0].data)
    exec {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = local.eks_exec_args
    }
  }
}
