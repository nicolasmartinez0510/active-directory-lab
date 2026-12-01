mock_provider "aws" {}

run "allows_only_directory_peers" {
  command = plan

  module {
    source = "../modules/security"
  }

  variables {
    name_prefix = "adlab-test"
    vpc_id      = "vpc-0123456789abcdef0"
    tags = {
      Project     = "active-directory-lab"
      Environment = "test"
      ManagedBy   = "terraform"
    }
  }

  assert {
    condition     = output.domain_controller_ingress_ports["dns-tcp"].from_port == 53 && output.domain_controller_ingress_ports["kerberos-tcp"].from_port == 88 && output.domain_controller_ingress_ports["ldap-tcp"].from_port == 389 && output.domain_controller_ingress_ports["gc-tcp"].from_port == 3268
    error_message = "Domain controller ingress is missing a required directory port."
  }

  assert {
    condition     = length(output.ingress_ipv4_cidrs) == 0 && length(output.https_egress_cidrs) == 0
    error_message = "Directory ingress must reference security groups, and HTTPS egress must stay empty."
  }
}

run "prepares_session_manager_role" {
  command = plan

  module {
    source = "../modules/iam"
  }

  variables {
    name_prefix = "adlab-test"
    tags = {
      Project     = "active-directory-lab"
      Environment = "test"
      ManagedBy   = "terraform"
    }
  }

  assert {
    condition     = output.aws_managed_ssm_policy_attached == false && output.instance_profile_name == "adlab-test-ssm"
    error_message = "The shared IAM module must not require the AWS managed SSM policy."
  }
}

run "keeps_instances_private" {
  command = plan

  module {
    source = "../modules/compute"
  }

  variables {
    name_prefix               = "adlab-test"
    subnet_id                 = "subnet-0123456789abcdef0"
    subnet_cidr               = "10.100.1.0/24"
    ami_id                    = "ami-0123456789abcdef0"
    ebs_encrypted             = false
    iam_instance_profile_name = "adlab-test-ssm"
    security_group_ids = {
      domain_controller = "sg-0123456789abcdef0"
      member            = "sg-0123456789abcdef1"
    }
    tags = {
      Project     = "active-directory-lab"
      Environment = "test"
      ManagedBy   = "terraform"
    }
  }

  assert {
    condition     = output.private_ips["dc01"] == "10.100.1.10" && output.private_ips["client01"] == "10.100.1.20"
    error_message = "Instance addresses drifted from the lab standard."
  }

  assert {
    condition     = output.associate_public_ip["dc01"] == false && output.associate_public_ip["client01"] == false
    error_message = "Instances must not associate a public IP."
  }

  assert {
    condition     = output.dc02_deployed == false && output.dc02_private_ip == "10.100.1.11"
    error_message = "DC02 must stay reserved rather than deployed."
  }

  assert {
    condition     = output.computer_names["dc01"] == "DC01" && output.computer_names["client01"] == "CLIENT01"
    error_message = "Computer name tags must match the lab hosts."
  }
}
