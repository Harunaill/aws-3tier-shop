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

variable "tf_state_bucket" {
  description = "S3 bucket name for shared Terraform remote state"
  type        = string
}

data "terraform_remote_state" "shared" {
  backend = "s3"
  config = {
    bucket = var.tf_state_bucket
    key    = "env/shared/terraform.tfstate"
    region = "ap-northeast-2"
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
  enable_nat_gateway  = true
  single_nat_gateway  = true
}

module "security" {
  source   = "../../modules/security"
  name     = "shop-dev"
  vpc_id   = module.vpc.vpc_id
  app_port = 8080
}

module "nat_instance" {
  source           = "../../modules/nat_instance"
  name             = "shop-dev"
  vpc_id           = module.vpc.vpc_id
  public_subnet_id = module.vpc.public_subnet_ids[0]
  app_subnet_cidrs = ["10.0.11.0/24", "10.0.12.0/24"]
  app_rt_ids       = module.vpc.app_rt_ids
  instance_type    = "t3.nano"
}

module "alb" {
  source            = "../../modules/alb"
  name              = "shop-dev"
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids
  alb_sg_id         = module.security.alb_sg_id
  enable_https      = true
  certificate_arn   = data.terraform_remote_state.shared.outputs.certificate_arn
  zone_id           = data.terraform_remote_state.shared.outputs.zone_id
  domain_name       = "harunaill.shop"
  app_port          = 8080
}

module "rds" {
  source         = "../../modules/rds"
  name           = "shop-dev"
  db_subnet_ids  = module.vpc.db_subnet_ids
  db_sg_id       = module.security.db_sg_id
  instance_class = "db.t4g.micro"
  multi_az       = true
}

module "compute" {
  source           = "../../modules/compute"
  name             = "shop-dev"
  app_subnet_ids   = module.vpc.app_subnet_ids
  app_sg_id        = module.security.app_sg_id
  target_group_arn = module.alb.target_group_arn
  db_endpoint      = module.rds.db_endpoint
  db_secret_arn    = module.rds.db_secret_arn
  instance_type    = "t3.micro"
  min_size         = 1
  max_size         = 2
  desired_capacity = 2
  depends_on       = [module.vpc, module.rds]
}

output "site_url" { value = "https://harunaill.shop" }
output "alb_dns_name" { value = module.alb.alb_dns_name }
output "db_endpoint" { value = module.rds.db_endpoint }
