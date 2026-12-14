variable "postgres" {
  type = object({ flavor = string, size_gb = number })
}

data "vkcs_compute_flavor" "postgres" {
  name = var.postgres.flavor
}

resource "vkcs_networking_secgroup" "postgres" {
  name = "${var.env}-postgres"
  sdn  = vkcs_networking_network.private.sdn
}

resource "vkcs_networking_secgroup_rule" "postgres" {
  security_group_id = vkcs_networking_secgroup.postgres.id
  sdn               = vkcs_networking_network.private.sdn
  direction         = "ingress"
  protocol          = "tcp"
  remote_ip_prefix  = vkcs_networking_subnet.subnet["app"].cidr
  port_range_min    = 5432
  port_range_max    = 5432
}

resource "vkcs_db_instance" "postgres" {
  count = local.multi_az ? 0 : 1

  name                = "${var.env}-postgres"
  availability_zone   = one(local.zones)
  flavor_id           = data.vkcs_compute_flavor.postgres.id
  size                = var.postgres.size_gb
  volume_type         = "ceph-ssd"
  floating_ip_enabled = false

  datastore {
    type    = "postgresql"
    version = "16"
  }

  network {
    uuid            = vkcs_networking_network.private.id
    subnet_id       = vkcs_networking_subnet.subnet["db"].id
    security_groups = [vkcs_networking_secgroup.postgres.id]
  }

  depends_on = [vkcs_networking_router_interface.subnet]
}

resource "vkcs_db_cluster" "postgres" {
  count = local.multi_az ? 1 : 0

  name                = "${var.env}-postgres"
  availability_zones  = local.zones
  cluster_size        = length(local.zones)
  flavor_id           = data.vkcs_compute_flavor.postgres.id
  volume_size         = var.postgres.size_gb
  volume_type         = "ceph-ssd"
  floating_ip_enabled = false

  datastore {
    type    = "postgresql_multiaz"
    version = "16"
  }

  network {
    uuid            = vkcs_networking_network.private.id
    subnet_id       = vkcs_networking_subnet.subnet["db"].id
    security_groups = [vkcs_networking_secgroup.postgres.id]
  }

  depends_on = [vkcs_networking_router_interface.subnet]
}

resource "vkcs_db_database" "assistant" {
  name    = "assistant"
  dbms_id = local.multi_az ? vkcs_db_cluster.postgres[0].id : vkcs_db_instance.postgres[0].id
}
