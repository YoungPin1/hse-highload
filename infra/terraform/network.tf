variable "env" { type = string }
variable "network_cidr" { type = string }

data "vkcs_networking_network" "internet" {
  name = "internet"
  sdn  = "sprut"
}

resource "vkcs_networking_network" "private" {
  name           = "${var.env}-network"
  admin_state_up = true
  sdn            = "sprut"
}

resource "vkcs_networking_subnet" "subnet" {
  for_each = { app = 1, gpu = 2, db = 3 }

  name       = "${var.env}-${each.key}"
  sdn        = vkcs_networking_network.private.sdn
  network_id = vkcs_networking_network.private.id
  cidr       = cidrsubnet(var.network_cidr, 8, each.value)
}

resource "vkcs_networking_router" "router" {
  name                = "${var.env}-router"
  sdn                 = vkcs_networking_network.private.sdn
  external_network_id = data.vkcs_networking_network.internet.id
}

resource "vkcs_networking_router_interface" "subnet" {
  for_each = vkcs_networking_subnet.subnet

  sdn       = vkcs_networking_network.private.sdn
  router_id = vkcs_networking_router.router.id
  subnet_id = each.value.id
}
