variable "aws_region" {
  type    = string
  default = "ap-south-1"
}

variable "ami_id" {
  description = "Valid Ubuntu AMI ID for selected region"
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "ssh_cidr" {
  description = "Trusted IP CIDR, for example your public IP /32"
  type        = string
}
