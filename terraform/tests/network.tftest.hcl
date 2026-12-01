mock_provider "aws" {}

run "builds_private_network" {
  command = plan

  module {
    source = "../modules/network"
  }

  variables {
    name_prefix          = "adlab-test"
    vpc_cidr             = "10.100.0.0/16"
    subnet_cidr          = "10.100.1.0/24"
    availability_zone    = "us-east-1a"
    domain_name          = "ad.empresa.test"
    domain_controller_ip = "10.100.1.10"
    tags = {
      Project     = "active-directory-lab"
      Environment = "test"
      ManagedBy   = "terraform"
    }
  }

  assert {
    condition     = output.vpc_cidr == "10.100.0.0/16" && output.subnet_cidr == "10.100.1.0/24"
    error_message = "The lab network CIDRs changed."
  }

  assert {
    condition     = output.map_public_ip_on_launch == false
    error_message = "The subnet must not map public IP addresses."
  }

  assert {
    condition     = output.dns_support_enabled == true && output.dns_hostnames_enabled == true
    error_message = "VPC DNS support and hostnames must both be enabled."
  }

  assert {
    condition     = output.domain_name == "ad.empresa.test" && contains(output.domain_name_servers, "10.100.1.10")
    error_message = "DHCP options must publish the lab domain and DC01."
  }

  assert {
    condition     = output.dhcp_tags["Name"] == "adlab-test-dhcp" && output.dhcp_tags["LabComponent"] == "network" && output.dhcp_tags["Project"] == "active-directory-lab" && output.dhcp_tags["ManagedBy"] == "terraform"
    error_message = "DHCP options must keep the declared lab tags."
  }
}

run "rejects_subnet_outside_vpc" {
  command = plan

  module {
    source = "../modules/network"
  }

  variables {
    name_prefix          = "adlab-test"
    vpc_cidr             = "10.100.0.0/16"
    subnet_cidr          = "192.168.1.0/24"
    availability_zone    = "us-east-1a"
    domain_name          = "ad.empresa.test"
    domain_controller_ip = "192.168.1.10"
    tags = {
      Project     = "active-directory-lab"
      Environment = "test"
      ManagedBy   = "terraform"
    }
  }

  expect_failures = [
    terraform_data.cidr_guard
  ]
}
