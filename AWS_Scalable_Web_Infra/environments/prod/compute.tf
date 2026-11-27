module "alb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "~> 9.0"

  name    = "${local.name}-alb"
  vpc_id  = module.vpc.vpc_id
  subnets = module.vpc.public_subnets

  enable_deletion_protection = false
  create_security_group      = false
  security_groups            = [module.alb_sg.security_group_id]

  listeners = {
    http = {
      port     = 80
      protocol = "HTTP"
      forward = {
        target_group_key = "app"
      }
    }
  }

  target_groups = {
    app = {
      name_prefix       = "app-"
      protocol          = "HTTP"
      port              = 8000
      target_type       = "instance"
      create_attachment = false

      health_check = {
        path                = "/health"
        healthy_threshold   = 2
        unhealthy_threshold = 3
        interval            = 30
        matcher             = "200"
      }
    }
  }
}

resource "aws_iam_role" "asg_ec2" {
  name = "${local.name}-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "asg_ssm" {
  role       = aws_iam_role.asg_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "asg_app_access" {
  name = "${local.name}-ec2-app-policy"
  role = aws_iam_role.asg_ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:ListBucket"]
        Resource = [module.static_assets_bucket.s3_bucket_arn, "${module.static_assets_bucket.s3_bucket_arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [module.rds.db_instance_master_user_secret_arn]
      }
    ]
  })
}

resource "aws_iam_instance_profile" "asg_ec2" {
  name = "${local.name}-ec2-profile"
  role = aws_iam_role.asg_ec2.name
}

resource "aws_launch_template" "app" {
  name_prefix   = "${local.name}-lt-"
  image_id      = data.aws_ami.al2023.id
  instance_type = var.instance_type

  vpc_security_group_ids = [module.app_sg.security_group_id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.asg_ec2.arn
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(<<-EOF
    #!/bin/bash
    dnf update -y
    dnf install -y python3-pip git
    pip3 install flask gunicorn boto3

    mkdir -p /opt/webapp
    cat << 'PYEOF' > /opt/webapp/app.py
    import os, socket
    from flask import Flask, jsonify

    app = Flask(__name__)

    @app.route("/")
    def index():
        return jsonify({
            "status": "running",
            "hostname": socket.gethostname(),
            "db_endpoint": os.environ.get("DB_ENDPOINT"),
            "static_bucket": os.environ.get("STATIC_BUCKET")
        })

    @app.route("/health")
    def health():
        return "OK", 200
    PYEOF

    cat << 'SVCEOF' > /etc/systemd/system/webapp.service
    [Unit]
    Description=Gunicorn Webapp
    After=network.target

    [Service]
    Environment="DB_ENDPOINT=${module.rds.db_instance_address}"
    Environment="DB_SECRET_ARN=${module.rds.db_instance_master_user_secret_arn}"
    Environment="STATIC_BUCKET=${module.static_assets_bucket.s3_bucket_id}"
    WorkingDirectory=/opt/webapp
    ExecStart=/usr/local/bin/gunicorn --workers 3 --bind 0.0.0.0:8000 app:app
    Restart=always

    [Install]
    WantedBy=multi-user.target
    SVCEOF

    systemctl daemon-reload
    systemctl enable --now webapp
  EOF
  )

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${local.name}-app"
    }
  }
}

resource "aws_autoscaling_group" "app" {
  name                      = "${local.name}-asg"
  min_size                  = var.min_size
  max_size                  = var.max_size
  desired_capacity          = var.desired_capacity
  vpc_zone_identifier       = module.vpc.private_subnets
  target_group_arns         = [module.alb.target_groups["app"].arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${local.name}-asg-instance"
    propagate_at_launch = true
  }
}

resource "aws_autoscaling_policy" "cpu_target" {
  name                   = "${local.name}-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 60.0
  }
}
