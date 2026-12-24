variable "name" { type = string }
variable "vpc_id" { type = string }
variable "public_subnet_id" { type = string }
variable "app_subnet_cidrs" { type = list(string) }
variable "app_rt_ids" { type = list(string) }
variable "instance_type" {
  type    = string
  default = "t3.nano"
}
