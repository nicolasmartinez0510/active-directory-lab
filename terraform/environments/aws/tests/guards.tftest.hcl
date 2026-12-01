mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
      arn        = "arn:aws:iam::123456789012:root"
      user_id    = "AIDALABTEST"
    }
  }

  mock_data "aws_ami" {
    defaults = {
      id           = "ami-0123456789abcdef0"
      architecture = "x86_64"
      owner_id     = "801119661308"
    }
  }
}

run "accepts_matching_account" {
  command = plan

  variables {
    region              = "us-east-1"
    aws_profile         = "adlab"
    expected_account_id = "123456789012"
    allow_real_aws      = true
    availability_zone   = "us-east-1a"
    ebs_encrypted       = true
  }

  assert {
    condition     = output.account_id == "123456789012"
    error_message = "The plan must stay in the expected account."
  }

  assert {
    condition     = output.private_ips["dc01"] == "10.100.1.10" && output.public_ips["dc01"] == null
    error_message = "DC01 must stay private at 10.100.1.10."
  }

  assert {
    condition     = output.root_volume_encrypted["dc01"] == true && output.root_volume_encrypted["client01"] == true
    error_message = "AWS root volumes must be encrypted."
  }

  assert {
    condition     = output.dc02_deployed == false
    error_message = "DC02 must not be deployed by the prepared configuration."
  }
}

run "rejects_disabled_latch" {
  command = plan

  variables {
    region              = "us-east-1"
    aws_profile         = "adlab"
    expected_account_id = "123456789012"
    allow_real_aws      = false
    availability_zone   = "us-east-1a"
  }

  expect_failures = [
    terraform_data.account_guard
  ]
}

run "rejects_unexpected_account" {
  command = plan

  variables {
    region              = "us-east-1"
    aws_profile         = "adlab"
    expected_account_id = "210987654321"
    allow_real_aws      = true
    availability_zone   = "us-east-1a"
  }

  expect_failures = [
    terraform_data.account_guard
  ]
}
