bucket       = "hse-highload-tfstate"
key          = "dev/terraform.tfstate"
region       = "ru-central1"
endpoints    = { s3 = "https://storage.yandexcloud.net" }
use_lockfile = true
