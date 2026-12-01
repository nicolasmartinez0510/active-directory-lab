mock_provider "aws" {}

run "plans_private_lab" {
  command = plan

  assert {
    condition     = output.execution_target == "localstack"
    error_message = "Local environment must target LocalStack."
  }

  assert {
    condition     = output.localstack_endpoint == "http://127.0.0.1:4566"
    error_message = "Local endpoint must stay on the loopback LocalStack port."
  }

  assert {
    condition     = output.private_ips["dc01"] == "10.100.1.10" && output.private_ips["client01"] == "10.100.1.20"
    error_message = "DC01 and CLIENT01 must keep their lab addresses."
  }

  assert {
    condition     = output.public_ips["dc01"] == null && output.public_ips["client01"] == null
    error_message = "Local instances must not receive public addresses."
  }

  assert {
    condition     = output.dc02_deployed == false && output.dc02_private_ip == "10.100.1.11"
    error_message = "DC02 must remain undeployed while its address stays reserved."
  }
}
