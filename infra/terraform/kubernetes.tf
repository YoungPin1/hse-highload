variable "pod_cidrs" {
  type = object({ app = string, gpu = string })
}

variable "nodes" {
  type = map(object({ app = number, h200 = number, l40s = number }))
}

locals {
  zones    = keys(var.nodes)
  multi_az = length(local.zones) > 1

  flavors = {
    app  = "STD3-16-32"
    h200 = "GPU-240-2048-H200-8"
    l40s = "GPU3-64-448-L40S-4"
  }

  groups = flatten([
    for zone, pools in var.nodes : [
      for pool, count in pools : { zone = zone, pool = pool, count = count }
    ]
  ])
}

data "vkcs_compute_flavor" "master" {
  name = "STD3-4-8"
}

data "vkcs_compute_flavor" "worker" {
  for_each = local.flavors
  name     = each.value
}

resource "vkcs_kubernetes_cluster_v2" "cluster" {
  for_each = var.pod_cidrs

  name               = "${var.env}-${each.key}"
  version            = "v1.35.6"
  cluster_type       = local.multi_az ? "regional" : "standard"
  availability_zones = local.zones
  master_count       = length(local.zones)
  master_flavor      = data.vkcs_compute_flavor.master.id

  network_id             = vkcs_networking_network.private.id
  subnet_id              = vkcs_networking_subnet.subnet[each.key].id
  loadbalancer_subnet_id = vkcs_networking_subnet.subnet[each.key].id
  external_network_id    = data.vkcs_networking_network.internet.id
  network_plugin         = "calico"
  pods_ipv4_cidr         = each.value
  public_ip              = false

  depends_on = [vkcs_networking_router_interface.subnet]
}

resource "vkcs_kubernetes_node_group_v2" "workers" {
  for_each = { for g in local.groups : "${g.pool}-${lower(g.zone)}" => g }

  name                   = each.key
  cluster_id             = vkcs_kubernetes_cluster_v2.cluster[each.value.pool == "app" ? "app" : "gpu"].id
  availability_zone      = each.value.zone
  node_flavor            = data.vkcs_compute_flavor.worker[each.value.pool].id
  labels                 = { pool = each.value.pool }
  scale_type             = "fixed_scale"
  fixed_scale_node_count = each.value.count
  parallel_upgrade_chunk = 10

  disk_type = "ceph-ssd"
  disk_size = each.value.pool == "app" ? 100 : 512
}
