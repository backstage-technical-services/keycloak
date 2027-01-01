output "id" {
  value = keycloak_openid_client.default.id
}

output "client_id" {
  value = keycloak_openid_client.default.client_id
}

output "service_account_user_id" {
  value = keycloak_openid_client.default.service_account_user_id
}

output "client_roles_mapper_config" {
  value = one(keycloak_generic_protocol_mapper.client_roles[*].config)
}

output "hardcoded_claim_mapper_configs" {
  value = { for claim, mapper in keycloak_generic_protocol_mapper.hardcoded_claim : claim => mapper.config }
}

output "client_roles" {
  value = merge(
    local.restrict_access ? { client-access = keycloak_role.restrict_account[0].id } : {},
    { for name, role in keycloak_role.default : name => role.id },
  )
}
