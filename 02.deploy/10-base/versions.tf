terraform {
  required_version = ">= 1.10.0, < 2.0.0"
  backend "s3" {} # key: tasks/<task>/base.tfstate
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.80" }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    # "task" on every resource: cost per task comes from this tag.
    tags = { platform = var.prefix, managed-by = "terraform", task = var.task_name }
  }
}

data "terraform_remote_state" "eks" {
  backend = "s3"
  config  = { bucket = var.state_bucket, key = "infra/eks.tfstate", region = var.region }
}
