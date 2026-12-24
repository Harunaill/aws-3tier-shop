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
      Environment = "dev"
      ManagedBy   = "terraform"
    }
  }
}

module "vpc" {
  source              = "../../modules/vpc"
  name                = "shop-dev"
  cidr_block          = "10.0.0.0/16"
  azs                 = ["ap-northeast-2a", "ap-northeast-2c"]
  public_subnet_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
  app_subnet_cidrs    = ["10.0.11.0/24", "10.0.12.0/24"]
  db_subnet_cidrs     = ["10.0.21.0/24", "10.0.22.0/24"]
  enable_nat_gateway  = false
  single_nat_gateway  = true
}

output "vpc_id" { value = module.vpc.vpc_id }

module "security" {
  source   = "../../modules/security"
  name     = "shop-dev"
  vpc_id   = module.vpc.vpc_id
  app_port = 8080
}

output "security_group_ids" {
  value = {
    alb = module.security.alb_sg_id
    app = module.security.app_sg_id
    db  = module.security.db_sg_id
  }
}

module "dns" {
  source      = "../../modules/dns"
  domain_name = "harunaill.shop"
}

output "route53_name_servers" { value = module.dns.name_servers }
output "route53_zone_id"      { value = module.dns.zone_id }

module "acm" {
  source      = "../../modules/acm"
  domain_name = "harunaill.shop"
  zone_id     = module.dns.zone_id
}

output "acm_certificate_arn" { value = module.acm.certificate_arn }

module "alb" {
  source            = "../../modules/alb"
  name              = "shop-dev"
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids
  alb_sg_id         = module.security.alb_sg_id
  enable_https      = true
  certificate_arn   = module.acm.certificate_arn
  zone_id           = module.dns.zone_id
  domain_name       = "harunaill.shop"
  app_port          = 8080
}

module "compute" {
  source           = "../../modules/compute"
  name             = "shop-dev"
  app_subnet_ids   = module.vpc.app_subnet_ids
  app_sg_id        = module.security.app_sg_id
  target_group_arn = module.alb.target_group_arn
  instance_type    = "t3.micro"
  min_size         = 1
  max_size         = 2
  desired_capacity = 2
}

output "alb_dns_name" { value = module.alb.alb_dns_name }
output "site_url"     { value = "https://harunaill.shop" }

module "rds" {
  source         = "../../modules/rds"
  name           = "shop-dev"
  db_subnet_ids  = module.vpc.db_subnet_ids
  db_sg_id       = module.security.db_sg_id
  instance_class = "db.t4g.micro"
  multi_az       = false
}

output "db_endpoint"   { value = module.rds.db_endpoint }
output "db_secret_arn" { value = module.rds.db_secret_arn }
