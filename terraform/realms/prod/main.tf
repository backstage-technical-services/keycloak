locals {
  default_tags = {
    managed-by = "Terraform"
    owner      = "backstage"
    repo       = "backstage/keycloak"
    realm      = "prod"
  }
}

data "aws_ssm_parameter" "smtp_credentials" {
  name = "/backstage/keycloak/smtp-credentials"
}

resource "keycloak_openid_group_membership_protocol_mapper" "wireguard_portal_groups" {
  realm_id   = module.realm.id
  client_id  = module.realm.clients["wireguard-portal"].id
  name       = "groups"
  claim_name = "groups"
  full_path  = false
}

module "realm" {
  source = "../../modules/realm"

  name   = "prod"
  config = yamldecode(file("${path.module}/../../../realms/prod.yaml"))

  smtp = {
    host     = "smtp.gmail.com"
    port     = 587
    starttls = true
    username = jsondecode(data.aws_ssm_parameter.smtp_credentials.value)["username"]
    password = jsondecode(data.aws_ssm_parameter.smtp_credentials.value)["password"]
  }
}
