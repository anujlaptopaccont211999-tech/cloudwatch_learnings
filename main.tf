provider "aws" {
  region = "us-east-1"
  access_key = ""
  secret_key = ""
}

# -----------------------------
# IAM Role + Policy for CloudWatch Agent
# -----------------------------
resource "aws_iam_role" "cwagent_role" {
  name = "cwagent-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "cwagent_attach" {
  role       = aws_iam_role.cwagent_role.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "cwagent_profile" {
  name = "cwagent-instance-profile"
  role = aws_iam_role.cwagent_role.name
}

# -----------------------------
# Security Group
# -----------------------------
resource "aws_security_group" "cw_sg" {
  name        = "cwagent-sg"
  description = "Allow SSH"
  vpc_id      = "vpc-0e63dbd52ae7be8fd"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# -----------------------------
# EC2 Instance with CloudWatch Agent
# -----------------------------
resource "aws_instance" "cwagent_ec2" {
  ami                    = "ami-08c40ec9ead489470" # Ubuntu 22.04 in us-east-1, update if needed
  instance_type          = "t2.micro"
  subnet_id              = "subnet-09410d5039bd2c286"
  vpc_security_group_ids = [aws_security_group.cw_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.cwagent_profile.name
  key_name               = "my-deployment-key-pair"

  user_data = <<-EOF
    #!/bin/bash
    apt-get update -y
    apt-get install -y amazon-cloudwatch-agent jq

    cat <<EOT > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json
    {
      "agent": {
        "metrics_collection_interval": 60,
        "run_as_user": "cwagent"
      },
      "metrics": {
        "metrics_collected": {
          "cpu": {
            "measurement": ["usage_idle", "usage_system", "usage_user"],
            "metrics_collection_interval": 60,
            "resources": ["*"]
          },
          "mem": {
            "measurement": ["mem_used_percent"],
            "metrics_collection_interval": 60
          },
          "disk": {
            "measurement": ["used_percent"],
            "metrics_collection_interval": 60,
            "resources": ["*"]
          }
        }
      },
      "logs": {
        "logs_collected": {
          "files": {
            "collect_list": [
              {
                "file_path": "/var/log/syslog",
                "log_group_name": "syslog",
                "log_stream_name": "{instance_id}",
                "retention_in_days": 7
              }
            ]
          }
        }
      }
    }
    EOT

    systemctl enable amazon-cloudwatch-agent
    systemctl start amazon-cloudwatch-agent
  EOF

  tags = {
    Name = "CloudWatchAgentDemo"
  }
}

# -----------------------------
# SNS Topic + Subscription
# -----------------------------
resource "aws_sns_topic" "alarm_topic" {
  name = "cloudwatch-alarm-topic"
}

resource "aws_sns_topic_subscription" "alarm_email" {
  topic_arn = aws_sns_topic.alarm_topic.arn
  protocol  = "email"
  endpoint  = "antilanuj26@gmail.com" # <-- change this
}

# -----------------------------
# CloudWatch Alarm (CPU > 70%)
# -----------------------------
resource "aws_cloudwatch_metric_alarm" "cpu_alarm" {
  alarm_name          = "HighCPUUtilization"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CPUUtilization"
  namespace           = "CWAgent"
  period              = 60
  statistic           = "Average"
  threshold           = 70
  alarm_description   = "Alarm when CPU > 70% for 2 minutes"
  alarm_actions       = [aws_sns_topic.alarm_topic.arn]

  dimensions = {
    InstanceId = aws_instance.cwagent_ec2.id
  }
}
