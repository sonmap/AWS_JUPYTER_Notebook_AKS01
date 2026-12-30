variable "prefix" { type = string }
variable "region" { type = string }
variable "state_bucket" { type = string }

variable "alb_internal" {
  type    = bool
  default = true
}
# ACM certificate of the access domain. "" = HTTP 80 only (test).
variable "certificate_arn" {
  type    = string
  default = ""
}
variable "lb_controller_chart_version" {
  type    = string
  default = "1.11.0"
}
variable "image_keep_count" {
  type    = number
  default = 20
}
