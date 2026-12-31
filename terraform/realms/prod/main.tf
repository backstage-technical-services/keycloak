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

resource "keycloak_openid_hardcoded_claim_protocol_mapper" "netbird_groups" {
  realm_id         = module.realm.id
  client_id        = module.realm.clients["netbird"].id
  name             = "groups"
  claim_name       = "groups"
  claim_value      = "SSO Users"
  claim_value_type = "String"

  add_to_id_token     = true
  add_to_access_token = true
  add_to_userinfo     = true
}
