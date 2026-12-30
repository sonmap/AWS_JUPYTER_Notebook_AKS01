terraform {
  required_version = ">= 1.10.0, < 2.0.0"
  backend "s3" {} # key: tasks/<task>/workload.tfstate
  required_providers {
    aws        = { source = "hashicorp/aws", version = "~> 5.80" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.35" }
    random     = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { platform = var.prefix, managed-by = "terraform", task = var.task_name }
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

data "terraform_remote_state" "platform" {
  backend = "s3"
  config  = { bucket = var.state_bucket, key = "infra/platform.tfstate", region = var.region }
}

data "terraform_remote_state" "base" {
  backend = "s3"
  config  = { bucket = var.state_bucket, key = "tasks/${var.task_name}/base.tfstate", region = var.region }
}

data "aws_eks_cluster" "main" {
  name = data.terraform_remote_state.eks.outputs.cluster_name
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.main.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.main.certificate_authority[0].data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", data.aws_eks_cluster.main.name, "--region", var.region]
  }
}
