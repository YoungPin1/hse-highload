env          = "dev"
network_cidr = "10.10.0.0/16"

pod_cidrs = { app = "10.110.0.0/16", gpu = "10.111.0.0/16" }
nodes = {
  PA2 = { app = 1, h200 = 1, l40s = 1 }
}

postgres = { flavor = "STD3-2-8", size_gb = 10 }
