data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

resource "aws_security_group" "nat" {
  name        = "${var.name}-nat-sg"
  description = "NAT Instance: allow outbound forwarding from Private App subnets"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = var.app_subnet_cidrs
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-nat-sg" }
}

resource "aws_instance" "nat" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = var.public_subnet_id
  vpc_security_group_ids      = [aws_security_group.nat.id]
  associate_public_ip_address = true
  source_dest_check           = false

  user_data = <<-USERDATA
#!/bin/bash
dnf install -y iptables-services
systemctl enable --now iptables
sysctl -w net.ipv4.ip_forward=1
echo "net.ipv4.ip_forward = 1" >> /etc/sysctl.conf
IFACE=$(ip route show default | awk '/default/ {print $5}')
iptables -t nat -A POSTROUTING -o "$IFACE" -j MASQUERADE
service iptables save
USERDATA

  tags = { Name = "${var.name}-nat-instance" }
}

resource "aws_route" "app_to_nat" {
  count                  = length(var.app_rt_ids)
  route_table_id         = var.app_rt_ids[count.index]
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = aws_instance.nat.primary_network_interface_id
}
