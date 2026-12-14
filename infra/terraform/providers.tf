terraform {
  backend "s3" {
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
  }

  required_providers {
    vkcs = {
      source  = "vk-cs/vkcs"
      version = "0.19.1"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "6.33.0"
    }
  }
}

provider "vkcs" {
  region = "RegionOne"
}

provider "aws" {
  region  = "ru-msk"
  profile = "vk-s3"

  endpoints {
    s3 = "https://hb.vkcloud-storage.ru"
  }

  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

provider "aws" {
  alias   = "backup"
  region  = "ru-central1"
  profile = "yc-backup"

  endpoints {
    s3 = "https://storage.yandexcloud.net"
  }

  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}
