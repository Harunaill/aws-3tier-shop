data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

resource "aws_iam_role" "ssm" {
  name = "${var.name}-ec2-ssm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "${var.name}-ec2-ssm-profile"
  role = aws_iam_role.ssm.name
}

resource "aws_launch_template" "app" {
  name_prefix   = "${var.name}-app-"
  image_id      = data.aws_ami.al2023.id
  instance_type = var.instance_type

  iam_instance_profile {
    name = aws_iam_instance_profile.ssm.name
  }

  vpc_security_group_ids = [var.app_sg_id]

  user_data = base64encode(<<-USERDATA
#!/bin/bash
cat << 'PY' > /opt/shop_app.py
from http.server import HTTPServer, BaseHTTPRequestHandler
import json, socket

HOST = socket.gethostname()

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/health":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"status": "ok", "host": HOST}).encode())
            return
        html = f"""<!DOCTYPE html>
<html lang="ko"><head><meta charset="utf-8"><title>harunaill Cloud Shop</title>
<style>
body{{font-family:system-ui,sans-serif;background:#f8fafc;color:#0f172a;margin:0;padding:40px}}
.card{{max-width:680px;margin:0 auto;background:#fff;border:1px solid #cbd5e1;border-radius:16px;padding:32px}}
.badge{{display:inline-block;background:#e0f2fe;color:#0284c7;padding:4px 12px;border-radius:999px;font-size:13px;font-weight:600}}
.grid{{display:grid;grid-template-columns:1fr 1fr;gap:12px;margin-top:20px}}
.item{{background:#f1f5f9;padding:16px;border-radius:10px}}
.host{{margin-top:24px;font-size:13px;color:#475569;border-top:1px solid #e2e8f0;padding-top:12px}}
</style></head><body><div class="card">
<span class="badge">AWS 3-Tier · HTTPS Live</span>
<h1>harunaill Cloud Shop</h1>
<p>Route 53 + ACM(HTTPS) + ALB + Private EC2 Auto Scaling 동작 중</p>
<div class="grid">
<div class="item"><b>클라우드 티셔츠</b><br>29,000원</div>
<div class="item"><b>테라폼 머그컵</b><br>15,000원</div>
<div class="item"><b>DevOps 스티커팩</b><br>8,000원</div>
<div class="item"><b>리눅스 노트</b><br>12,000원</div>
</div>
<div class="host">응답 인스턴스: <b>{HOST}</b> (새로고침하면 분산 확인 가능)</div>
</div></body></html>"""
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(html.encode())
    def log_message(self, format, *args):
        pass

HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
PY
cat << 'SVC' > /etc/systemd/system/shop-app.service
[Unit]
Description=3-Tier Sample Shop App
After=network.target
[Service]
ExecStart=/usr/bin/python3 /opt/shop_app.py
Restart=always
[Install]
WantedBy=multi-user.target
SVC
systemctl daemon-reload
systemctl enable --now shop-app
USERDATA
  )

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.name}-app-ec2" }
  }
}

resource "aws_autoscaling_group" "app" {
  name                      = "${var.name}-app-asg"
  min_size                  = var.min_size
  max_size                  = var.max_size
  desired_capacity          = var.desired_capacity
  vpc_zone_identifier       = var.app_subnet_ids
  target_group_arns         = [var.target_group_arn]
  health_check_type         = "ELB"
  health_check_grace_period = 120

  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.name}-app-ec2"
    propagate_at_launch = true
  }
}
