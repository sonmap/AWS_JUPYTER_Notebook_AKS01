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
variable "display_name" {
  type    = string
  default = ""
}
# Jupyter login names (the part of each member's e-mail before "@").
variable "members" {
  type = list(string)
  validation {
    condition     = length(var.members) > 0 && alltrue([for name in var.members : can(regex("^[a-z][a-z0-9._-]{0,30}$", name))])
    error_message = "members: at least one login name of lower-case letters, digits, '.', '_' or '-'."
  }
}
# Image tag in the platform repository (e.g. "2027.01-1"), or a full image URI.
variable "image" { type = string }
variable "cpu" {
  type    = number
  default = 2
}
variable "memory_gib" {
  type    = number
  default = 8
}
variable "disk_gib" {
  type    = number
  default = 50
}
# false = Pod stopped (replicas 0). Disk, bucket and address stay.
variable "running" {
  type    = bool
  default = true
}
