variable "prefix" { type = string }
variable "region" { type = string }
variable "state_bucket" { type = string }

variable "task_name" {
  type = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,19}$", var.task_name))
    error_message = "task_name: lower-case letter first, then letters or digits, 2 to 20 characters."
  }
}
# Buckets the task may read (not write), e.g. the platform's shared data bucket.
variable "shared_read_buckets" {
  type    = list(string)
  default = []
}
# Optional permissions boundary for the task role (ARN). "" = none.
variable "permissions_boundary_arn" {
  type    = string
  default = ""
}
# true = "terraform destroy" also deletes a bucket that still has objects.
variable "bucket_force_destroy" {
  type    = bool
  default = false
}
