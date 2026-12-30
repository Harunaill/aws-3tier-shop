terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-northeast-2"
  default_tags {
    tags = {
      Project     = "aws-3tier-shop"
      Environment = "shared"
      ManagedBy   = "terraform"
    }
  }
}

module "dns" {
  source      = "../../modules/dns"
  domain_name = "harunaill.shop"
}

module "acm" {
  source      = "../../modules/acm"
  domain_name = "harunaill.shop"
  zone_id     = module.dns.zone_id
}

output "zone_id" {
  value = module.dns.zone_id
}

output "name_servers" {
  value = module.dns.name_servers
}

output "certificate_arn" {
  value = module.acm.certificate_arn
}
