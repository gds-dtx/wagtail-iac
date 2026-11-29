variable "type" {
  type = string
}

variable "width" {
  type    = number
  default = 24
}

variable "height" {
  type    = number
  default = 3
}

variable "x" {
  type    = number
  default = null
}

variable "y" {
  type    = number
  default = null
}

variable "properties" {
  type = any
}

variable "variables" {
  type    = map(any)
  default = {}
}

locals {
  properties_string = jsonencode(var.properties)
  properties        = templatestring(local.properties_string, var.variables)
}

output "json" {
  type = any
  value = {
    for k, v in {
      type       = var.type
      x          = var.x
      y          = var.y
      width      = var.width
      height     = var.height
      properties = jsondecode(local.properties)
    } : k => v if v != null
  }
}
