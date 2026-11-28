########################################################################################################################
# Full scope
########################################################################################################################
resource "keycloak_realm_client_policy_profile" "full_scope_disabled" {
  realm_id = keycloak_realm.default.id
  name     = "full-scope-disabled"

  executor {
    name = "full-scope-disabled"
    configuration = {
      auto-configure = "true"
    }
  }
}

resource "keycloak_realm_client_policy_profile_policy" "full_scope_disabled" {
  realm_id = keycloak_realm.default.id
  name     = "full-scope-disabled"
  profiles = [keycloak_realm_client_policy_profile.full_scope_disabled.name]

  condition {
    name = "client-access-type"
    configuration = {
      type = jsonencode(["confidential"])
    }
  }
}
