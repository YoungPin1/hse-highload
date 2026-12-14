env          = "prod"
network_cidr = "10.20.0.0/16"

pod_cidrs = { app = "10.120.0.0/16", gpu = "10.121.0.0/16" }
nodes = {
  PA2 = { app = 4, h200 = 4, l40s = 6 }
  ME1 = { app = 4, h200 = 4, l40s = 5 }
  GZ1 = { app = 4, h200 = 4, l40s = 5 }
}

postgres = { flavor = "STD3-16-32", size_gb = 2048 }
