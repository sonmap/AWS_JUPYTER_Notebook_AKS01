variable "prefix" { type = string }
variable "region" { type = string }
variable "state_bucket" { type = string } # not used here; every stage gets the same three

variable "vpc_cidr" {
  type    = string
  default = "10.60.0.0/16"
}
variable "az_count" {
  type    = number
  default = 2
  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "EKS and the load balancer need 2 or 3 zones."
  }
}
# ECR / STS / CloudWatch Logs endpoints: image pulls and tokens without the NAT gateway.
variable "interface_endpoints" {
  type    = bool
  default = false
}
