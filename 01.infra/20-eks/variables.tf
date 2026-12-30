variable "prefix" { type = string }
variable "region" { type = string }
variable "state_bucket" { type = string }

# null = the EKS default version at creation time.
variable "kubernetes_version" {
  type    = string
  default = null
}
variable "node_instance_types" {
  type    = list(string)
  default = ["m6i.xlarge"]
}
variable "node_min" {
  type    = number
  default = 1
}
variable "node_desired" {
  type    = number
  default = 2
}
variable "node_max" {
  type    = number
  default = 6
}
variable "node_disk_gib" {
  type    = number
  default = 100
}
# The API server is always reachable from the VPC. Public access is for a Jenkins
# outside the VPC; narrow the CIDR list to its address.
variable "endpoint_public_access" {
  type    = bool
  default = true
}
variable "endpoint_public_access_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}
# Extra cluster administrators (IAM role / user ARNs). The identity that creates
# the cluster (Jenkins) is an administrator already.
variable "admin_principal_arns" {
  type    = list(string)
  default = []
}
