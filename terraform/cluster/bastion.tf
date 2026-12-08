# A small SSM "tunnel host" is the only way kubectl reaches the private EKS API
# endpoint: no SSH key, no public IP, no open inbound port. Session Manager carries
# the tunnel over an outbound HTTPS connection (through the NAT gateway already in
# this VPC), so nothing has to be opened for it.
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_iam_role" "bastion" {
  name_prefix = "${var.project}-bastion-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "bastion_ssm" {
  role       = aws_iam_role.bastion.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "bastion" {
  name_prefix = "${var.project}-bastion-"
  role        = aws_iam_role.bastion.name
}

resource "aws_security_group" "bastion" {
  name_prefix = "${var.project}-bastion-"
  description = "SSM tunnel host: no ingress, HTTPS egress only (SSM + the EKS API)"
  vpc_id      = module.vpc.vpc_id

  egress {
    description = "HTTPS out, for SSM and the EKS API"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "bastion" {
  ami                    = nonsensitive(data.aws_ssm_parameter.al2023_arm64.value)
  instance_type          = "t4g.nano"
  subnet_id              = module.vpc.private_subnets[0]
  vpc_security_group_ids = [aws_security_group.bastion.id]
  iam_instance_profile   = aws_iam_instance_profile.bastion.name

  associate_public_ip_address = false
  ebs_optimized               = true
  monitoring                  = true

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  tags = {
    Name = "${var.project}-ssm-tunnel"
  }

  lifecycle {
    # The AMI drifts as Amazon publishes updates; this host is rebuilt with the
    # cluster each sitting anyway, so a stale AMI is never a live security issue.
    ignore_changes = [ami]
  }
}
