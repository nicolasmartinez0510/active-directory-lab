terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.74.0"
    }
  }

  # Keep this state separate from LocalStack. Move it to a remote backend
  # only after the target account, region, and locking strategy are chosen.
  backend "local" {
    path = "terraform.tfstate"
  }
}
