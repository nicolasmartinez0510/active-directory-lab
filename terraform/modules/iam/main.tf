# Instance role used later by SSM Session Manager.
# The customer managed policy is valid in LocalStack. The AWS managed policy is
# optional because LocalStack Community does not ship AWS managed policies.

terraform {
  required_version = ">= 1.11.0, < 2.0.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.74.0, < 7.0.0"
    }
  }
}

resource "aws_iam_role" "ssm" {
  name = "${var.name_prefix}-ssm"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
  tags = merge(var.tags, { Name = "${var.name_prefix}-ssm", LabComponent = "iam" })
}

resource "aws_iam_role_policy" "ssm" {
  name = "${var.name_prefix}-ssm"
  role = aws_iam_role.ssm.id
  # These Session Manager actions do not support resource-level restrictions.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "SessionManagerCore"
      Effect = "Allow"
      Action = [
        "ssm:UpdateInstanceInformation",
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
        "ec2messages:AcknowledgeMessage",
        "ec2messages:DeleteMessage",
        "ec2messages:FailMessage",
        "ec2messages:GetEndpoint",
        "ec2messages:GetMessages",
        "ec2messages:SendReply"
      ]
      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_managed" {
  count      = var.attach_aws_managed_ssm_policy ? 1 : 0
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "${var.name_prefix}-ssm"
  role = aws_iam_role.ssm.name
  tags = merge(var.tags, { Name = "${var.name_prefix}-ssm", LabComponent = "iam" })
}
