locals {
  restrict_access        = var.access_mode != "open"
  client_roles_mapper    = one([for mapper in var.mappers : mapper if mapper.type == "client-roles"])
  hardcoded_claim_mapper = one([for mapper in var.mappers : mapper if mapper.type == "hardcoded-claim"])
}

resource "keycloak_openid_client" "default" {
  realm_id    = var.realm.id
  client_id   = var.client_id
  name        = var.name
  access_type = var.public ? "PUBLIC" : "CONFIDENTIAL"

  standard_flow_enabled                     = var.enabled_flows.standard
  direct_access_grants_enabled              = var.enabled_flows.direct_access_grants
  implicit_flow_enabled                     = var.enabled_flows.implicit
  service_accounts_enabled                  = var.enabled_flows.client_credentials
  oauth2_device_authorization_grant_enabled = var.enabled_flows.oauth_device_authorization

  valid_redirect_uris             = var.redirect_urls
  valid_post_logout_redirect_uris = var.logout_redirect_urls
  backchannel_logout_url          = var.backchannel_logout_url
  web_origins                     = var.enabled_flows.standard || var.enabled_flows.implicit || var.enabled_flows.direct_access_grants ? ["+"] : []

  use_refresh_tokens                    = true
  use_refresh_tokens_client_credentials = var.enabled_flows.client_credentials

  full_scope_allowed = false
}

resource "keycloak_openid_audience_protocol_mapper" "self_audience" {
  realm_id  = var.realm.id
  client_id = keycloak_openid_client.default.id
  name      = "${var.client_id} audience"

  included_client_audience = keycloak_openid_client.default.client_id
  add_to_id_token          = false
}

resource "keycloak_generic_protocol_mapper" "client_roles" {
  count = local.client_roles_mapper != null ? 1 : 0

  realm_id        = var.realm.id
  client_id       = keycloak_openid_client.default.id
  name            = "${var.client_id} roles"
  protocol        = "openid-connect"
  protocol_mapper = "oidc-usermodel-client-role-mapper"

  config = {
    "claim.name"                           = local.client_roles_mapper.claim
    "jsonType.label"                       = "String"
    "multivalued"                          = "true"
    "usermodel.clientRoleMapping.clientId" = keycloak_openid_client.default.client_id
    "access.token.claim"                   = tostring(local.client_roles_mapper["include-in"]["access-token"])
    "id.token.claim"                       = tostring(local.client_roles_mapper["include-in"]["id-token"])
    "userinfo.token.claim"                 = tostring(local.client_roles_mapper["include-in"]["userinfo"])
    "introspection.token.claim"            = tostring(local.client_roles_mapper["include-in"]["introspection"])
  }
}

resource "keycloak_generic_protocol_mapper" "hardcoded_claim" {
  count = local.hardcoded_claim_mapper != null ? 1 : 0

  realm_id        = var.realm.id
  client_id       = keycloak_openid_client.default.id
  name            = "${var.client_id} ${local.hardcoded_claim_mapper.claim}"
  protocol        = "openid-connect"
  protocol_mapper = "oidc-hardcoded-claim-mapper"

  config = {
    "claim.name"                = local.hardcoded_claim_mapper.claim
    "claim.value"               = local.hardcoded_claim_mapper.value
    "jsonType.label"            = local.hardcoded_claim_mapper["value-type"]
    "access.token.claim"        = tostring(local.hardcoded_claim_mapper["include-in"]["access-token"])
    "id.token.claim"            = tostring(local.hardcoded_claim_mapper["include-in"]["id-token"])
    "userinfo.token.claim"      = tostring(local.hardcoded_claim_mapper["include-in"]["userinfo"])
    "introspection.token.claim" = tostring(local.hardcoded_claim_mapper["include-in"]["introspection"])
  }
}

resource "keycloak_role" "default" {
  for_each = { for role in var.client_roles : role.name => role }

  realm_id    = var.realm.id
  client_id   = keycloak_openid_client.default.id
  name        = each.key
  description = each.value.description
}

resource "keycloak_role" "restrict_account" {
  count = local.restrict_access ? 1 : 0

  realm_id    = var.realm.id
  client_id   = keycloak_openid_client.default.id
  name        = "client-access"
  description = "Only users with this role can access this client"
}
