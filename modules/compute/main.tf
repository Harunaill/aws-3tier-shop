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

resource "aws_iam_role_policy" "secrets" {
  name = "${var.name}-ec2-db-secret"
  role = aws_iam_role.ssm.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = [var.db_secret_arn]
    }]
  })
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
exec > /var/log/user-data.log 2>&1
sleep 15
dnf install -y python3-pip
pip3 install --no-cache-dir pymysql boto3

cat << 'PYAPP' > /opt/shop_app.py
from http.server import HTTPServer, BaseHTTPRequestHandler
import json, os, socket, boto3, pymysql

HOST = socket.gethostname()
DB_HOST = "${var.db_endpoint}".split(":")[0]
DB_NAME = "shopdb"
DB_SECRET_ARN = "${var.db_secret_arn}"
AWS_REGION = "ap-northeast-2"

_cached_creds = None

def get_db_creds():
    global _cached_creds
    if _cached_creds is None:
        client = boto3.client("secretsmanager", region_name=AWS_REGION)
        resp = client.get_secret_value(SecretId=DB_SECRET_ARN)
        _cached_creds = json.loads(resp["SecretString"])
    return _cached_creds

def get_conn():
    c = get_db_creds()
    return pymysql.connect(
        host=DB_HOST,
        user=c["username"],
        password=c["password"],
        database=DB_NAME,
        cursorclass=pymysql.cursors.DictCursor,
        connect_timeout=5,
        autocommit=True,
    )

def ensure_table():
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute("""
                CREATE TABLE IF NOT EXISTS orders (
                    id INT AUTO_INCREMENT PRIMARY KEY,
                    item VARCHAR(100) NOT NULL,
                    qty INT NOT NULL DEFAULT 1,
                    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
                )
            """)

class Handler(BaseHTTPRequestHandler):
    def send_json(self, code, payload):
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.end_headers()
        self.wfile.write(json.dumps(payload, default=str, ensure_ascii=False).encode())

    def do_GET(self):
        if self.path == "/health":
            return self.send_json(200, {"status": "ok", "host": HOST})
        if self.path == "/orders":
            try:
                ensure_table()
                with get_conn() as conn:
                    with conn.cursor() as cur:
                        cur.execute("SELECT id, item, qty, created_at FROM orders ORDER BY id DESC LIMIT 20")
                        rows = cur.fetchall()
                return self.send_json(200, {"host": HOST, "orders": rows})
            except Exception as e:
                return self.send_json(500, {"error": str(e)})
        html = f"""<!DOCTYPE html>
<html lang="ko"><head><meta charset="utf-8"><title>harunaill Cloud Shop</title>
<style>
body{{font-family:system-ui,sans-serif;background:#f8fafc;color:#0f172a;margin:0;padding:40px}}
.card{{max-width:680px;margin:0 auto;background:#fff;border:1px solid #cbd5e1;border-radius:16px;padding:32px}}
.badge{{display:inline-block;background:#e0f2fe;color:#0284c7;padding:4px 12px;border-radius:999px;font-size:13px;font-weight:600}}
.host{{margin-top:24px;font-size:13px;color:#475569;border-top:1px solid #e2e8f0;padding-top:12px}}
</style></head><body><div class="card">
<span class="badge">AWS 3-Tier · RDS MySQL Live</span>
<h1>harunaill Cloud Shop</h1>
<p>POST /orders (DB INSERT) &middot; GET /orders (DB SELECT) 연동 완료</p>
<div class="host">응답 인스턴스: <b>{HOST}</b></div>
</div></body></html>"""
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(html.encode())

    def do_POST(self):
        if self.path == "/orders":
            try:
                length = int(self.headers.get("Content-Length", 0))
                body = json.loads(self.rfile.read(length) or b"{}")
                item = str(body.get("item", "클라우드 티셔츠"))
                qty = int(body.get("qty", 1))
                ensure_table()
                with get_conn() as conn:
                    with conn.cursor() as cur:
                        cur.execute("INSERT INTO orders (item, qty) VALUES (%s, %s)", (item, qty))
                        order_id = cur.lastrowid
                return self.send_json(201, {"host": HOST, "order_id": order_id, "item": item, "qty": qty})
            except Exception as e:
                return self.send_json(500, {"error": str(e)})
        return self.send_json(404, {"error": "not found"})

    def log_message(self, format, *args):
        pass

HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
PYAPP

cat << 'SVCFILE' > /etc/systemd/system/shop-app.service
[Unit]
Description=3-Tier Sample Shop App (RDS MySQL)
After=network.target
[Service]
ExecStart=/usr/bin/python3 /opt/shop_app.py
Restart=always
[Install]
WantedBy=multi-user.target
SVCFILE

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
  health_check_grace_period = 180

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
