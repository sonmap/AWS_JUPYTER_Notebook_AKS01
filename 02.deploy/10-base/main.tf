# What a task owns outside the cluster: its bucket and the IAM role its Pod uses.
# (GCP edition: the task project, its bucket and the notebook service account.)
data "aws_caller_identity" "current" {}

locals {
  bucket_name = "${var.prefix}-${var.task_name}-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket" "task" {
  bucket        = local.bucket_name
  force_destroy = var.bucket_force_destroy
}

resource "aws_s3_bucket_public_access_block" "task" {
  bucket                  = aws_s3_bucket.task.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "task" {
  bucket = aws_s3_bucket.task.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "task" {
  bucket = aws_s3_bucket.task.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# The only wall between tasks in one account: this role reaches its own bucket
# (read / write) and the listed shared buckets (read), nothing else.
data "aws_iam_policy_document" "task" {
  statement {
    sid       = "OwnBucketList"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.task.arn]
  }
  statement {
    sid       = "OwnBucketObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
    resources = ["${aws_s3_bucket.task.arn}/*"]
  }
  dynamic "statement" {
    for_each = length(var.shared_read_buckets) > 0 ? [1] : []
    content {
      sid       = "SharedRead"
      actions   = ["s3:ListBucket", "s3:GetBucketLocation", "s3:GetObject"]
      resources = flatten([for name in var.shared_read_buckets : ["arn:aws:s3:::${name}", "arn:aws:s3:::${name}/*"]])
    }
  }
}

resource "aws_iam_role" "task" {
  name                 = "role-${var.prefix}-${var.task_name}-jupyter"
  assume_role_policy   = data.terraform_remote_state.eks.outputs.pod_identity_trust_json
  permissions_boundary = var.permissions_boundary_arn == "" ? null : var.permissions_boundary_arn
}

resource "aws_iam_role_policy" "task" {
  name   = "task-data"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task.json
}

output "role_arn" { value = aws_iam_role.task.arn }
output "bucket_name" { value = aws_s3_bucket.task.bucket }
output "shared_read_buckets" { value = var.shared_read_buckets }
