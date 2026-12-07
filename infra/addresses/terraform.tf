terraform {
  # use_lockfile im S3-Backend gibt es ab Terraform 1.10
  required_version = ">= 1.10.0"

  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = "~> 3.4"
    }
  }

  # Derselbe Bucket wie infra/, aber ein eigener Schlüssel. So teilt sich die
  # Gruppe auch diesen State, und ein destroy in infra/ berührt ihn nicht.
  # Zugangsdaten aus AWS_ACCESS_KEY_ID und AWS_SECRET_ACCESS_KEY, siehe
  # infra/README.md. Für einen anderen Bucket:
  #   terraform init -backend-config="bucket=<name>"
  backend "s3" {
    bucket    = "cloudserv8-n8n-tfstate"
    key       = "addresses/terraform.tfstate"
    region    = "eu-central-1" # Pflichtfeld, Ceph ignoriert den Wert
    endpoints = { s3 = "https://s3.private-cloud.informatik.hs-fulda.de" }

    use_lockfile = true

    # Ceph ist kein AWS, siehe infra/terraform.tf
    use_path_style              = true
    skip_region_validation      = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
  }
}

# Zugangsdaten aus clouds.yaml, Eintrag "openstack", siehe infra/README.md
provider "openstack" {
  cloud = "openstack"

  # Keystone-Public-Endpoint zeigt noch auf eine VIP mit internem Zertifikat,
  # deshalb den Endpoint erzwingen
  endpoint_overrides = {
    "identity" = "https://private-cloud.informatik.hs-fulda.de:5000/v3/"
  }
}
