########################################################################################################################
# Roles in the ID token and userinfo
########################################################################################################################
data "keycloak_openid_client_scope" "roles" {
  realm_id = keycloak_realm.default.id
  name     = "roles"
}

resource "keycloak_openid_user_realm_role_protocol_mapper" "roles_id_token" {
  realm_id        = keycloak_realm.default.id
  client_scope_id = data.keycloak_openid_client_scope.roles.id
  name            = "realm roles (ID token, userinfo)"
  claim_name      = "realm_access.roles"
  multivalued     = true

  add_to_id_token            = true
  add_to_userinfo            = true
  add_to_access_token        = false
  add_to_token_introspection = false
}

resource "keycloak_openid_user_client_role_protocol_mapper" "roles_id_token" {
  realm_id        = keycloak_realm.default.id
  client_scope_id = data.keycloak_openid_client_scope.roles.id
  name            = "client roles (ID token, userinfo)"
  claim_name      = "resource_access.$${client_id}.roles"
  multivalued     = true

  add_to_id_token     = true
  add_to_userinfo     = true
  add_to_access_token = false
}

########################################################################################################################
# Audiences
########################################################################################################################
locals {
  builtin_default_client_scopes  = ["acr", "basic", "email", "profile", "roles", "web-origins"]
  builtin_optional_client_scopes = ["address", "microprofile-jwt", "offline_access", "organization", "phone"]

  audience_allowed_clients = {
    for client in var.config.clients : client.name => client.audience["allowed-clients"] if length(client.audience["allowed-clients"]) > 0
  }
  client_scope_assignments = {
    for client in var.config.clients : client.name => {
      service_account = client["auth-flows"]["client-credentials"]
      audiences = [
        for audience, allowed_clients in local.audience_allowed_clients : audience if contains(allowed_clients, client.name)
      ]
    }
  }
  audience_roles = { for entry in flatten([
    for audience in keys(local.audience_allowed_clients) : [
      for role, role_id in local.clients[audience].roles : {
        audience = audience
        role     = role
        role_id  = role_id
      }
    ]
  ]) : "${entry.audience}/${entry.role}" => entry }

  hardcoded_claim_mappers = {
    for client in var.config.clients : client.name => one([for mapper in client.mappers : mapper if mapper.type == "hardcoded-claim"])
    if anytrue([for mapper in client.mappers : mapper.type == "hardcoded-claim"])
  }
}

resource "keycloak_openid_client_scope" "audience" {
  for_each = local.audience_allowed_clients

  realm_id    = keycloak_realm.default.id
  name        = "audience:${each.key}"
  description = "Adds ${each.key} to the access token's audience, so ${each.key} accepts the token."
}

resource "keycloak_openid_audience_protocol_mapper" "audience" {
  for_each = local.audience_allowed_clients

  realm_id        = keycloak_realm.default.id
  client_scope_id = keycloak_openid_client_scope.audience[each.key].id
  name            = "${each.key} audience"

  included_client_audience = module.client[each.key].client_id
  add_to_id_token          = false
}

resource "keycloak_openid_client_scope" "audience_roles" {
  for_each = local.audience_allowed_clients

  realm_id    = keycloak_realm.default.id
  name        = "roles:${each.key}"
  description = "Adds the user's ${each.key} roles to the token. Only applies to users with at least one of them."
}

resource "keycloak_openid_user_realm_role_protocol_mapper" "audience_roles" {
  for_each = local.audience_allowed_clients

  realm_id        = keycloak_realm.default.id
  client_scope_id = keycloak_openid_client_scope.audience_roles[each.key].id
  name            = "realm roles"
  claim_name      = "realm_access.roles"
  multivalued     = true
}

resource "keycloak_openid_user_client_role_protocol_mapper" "audience_roles" {
  for_each = local.audience_allowed_clients

  realm_id                    = keycloak_realm.default.id
  client_scope_id             = keycloak_openid_client_scope.audience_roles[each.key].id
  name                        = "client roles"
  claim_name                  = "resource_access.${each.key}.roles"
  client_id_for_role_mappings = module.client[each.key].client_id
  multivalued                 = true
}

resource "keycloak_generic_protocol_mapper" "audience_roles" {
  for_each = toset([
    for client in var.config.clients : client.name
    if contains(keys(local.audience_allowed_clients), client.name) && anytrue([for mapper in client.mappers : mapper.type == "client-roles"])
  ])

  realm_id        = keycloak_realm.default.id
  client_scope_id = keycloak_openid_client_scope.audience_roles[each.key].id
  name            = "${each.key} roles"
  protocol        = "openid-connect"
  protocol_mapper = "oidc-usermodel-client-role-mapper"
  config          = module.client[each.key].client_roles_mapper_config
}

resource "keycloak_generic_protocol_mapper" "audience_hardcoded_claim" {
  for_each = toset([
    for client in var.config.clients : client.name
    if contains(keys(local.audience_allowed_clients), client.name) && anytrue([for mapper in client.mappers : mapper.type == "hardcoded-claim"])
  ])

  realm_id        = keycloak_realm.default.id
  client_scope_id = keycloak_openid_client_scope.audience_roles[each.key].id
  name            = "${each.key} ${local.hardcoded_claim_mappers[each.key].claim}"
  protocol        = "openid-connect"
  protocol_mapper = "oidc-hardcoded-claim-mapper"
  config          = module.client[each.key].hardcoded_claim_mapper_config
}

resource "keycloak_generic_role_mapper" "audience_roles" {
  for_each = local.audience_roles

  realm_id        = keycloak_realm.default.id
  client_scope_id = keycloak_openid_client_scope.audience_roles[each.value.audience].id
  role_id         = each.value.role_id
}

resource "keycloak_client_scope_assignments" "client" {
  for_each = local.client_scope_assignments

  realm_id  = keycloak_realm.default.id
  client_id = module.client[each.key].id
  default_scopes = concat(
    local.builtin_default_client_scopes,
    each.value.service_account ? ["service_account"] : [],
  )
  optional_scopes = concat(
    local.builtin_optional_client_scopes,
    [for audience in each.value.audiences : keycloak_openid_client_scope.audience[audience].name],
    [for audience in each.value.audiences : keycloak_openid_client_scope.audience_roles[audience].name],
  )
}
