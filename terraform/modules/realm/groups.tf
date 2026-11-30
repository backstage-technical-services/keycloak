locals {
  groups_depth_0 = { for group in var.config.groups : group.name => group }
  groups_depth_1 = { for group in flatten([
    for path, parent in local.groups_depth_0 : [for child in parent.groups : merge(child, { parent = path })]
  ]) : "${group.parent}/${group.name}" => group }
  groups_depth_2 = { for group in flatten([
    for path, parent in local.groups_depth_1 : [for child in parent.groups : merge(child, { parent = path })]
  ]) : "${group.parent}/${group.name}" => group }
  groups_depth_3 = { for group in flatten([
    for path, parent in local.groups_depth_2 : [for child in parent.groups : merge(child, { parent = path })]
  ]) : "${group.parent}/${group.name}" => group }
  groups_depth_4 = { for group in flatten([
    for path, parent in local.groups_depth_3 : [for child in parent.groups : merge(child, { parent = path })]
  ]) : "${group.parent}/${group.name}" => group }

  groups = merge(
    local.groups_depth_0,
    local.groups_depth_1,
    local.groups_depth_2,
    local.groups_depth_3,
    local.groups_depth_4,
  )

  group_client_roles = {
    for path, group in local.groups : path => distinct(concat(
      # Attach all roles specified in the group's "roles" list
      [
        for role in group.roles : local.clients[role.client].roles[role.name]
        if role.client != null
      ],
      # Attach the client-access role for any clients which specify this group as its access-mode
      [
        for client in var.config.clients : local.clients[client.name].roles["client-access"]
        if coalesce(client["access-mode"], var.config["default-access-mode"]) == path
      ],
    ))
  }
}

module "group_depth_0" {
  source = "../group"

  for_each = local.groups_depth_0

  realm        = keycloak_realm.default
  name         = each.value.name
  realm_roles  = [for role in each.value.roles : role.name if role.client == null]
  client_roles = local.group_client_roles[each.key]
}

module "group_depth_1" {
  source = "../group"

  for_each = local.groups_depth_1

  realm        = keycloak_realm.default
  parent_id    = module.group_depth_0[each.value.parent].id
  name         = each.value.name
  realm_roles  = [for role in each.value.roles : role.name if role.client == null]
  client_roles = local.group_client_roles[each.key]
}

module "group_depth_2" {
  source = "../group"

  for_each = local.groups_depth_2

  realm        = keycloak_realm.default
  parent_id    = module.group_depth_1[each.value.parent].id
  name         = each.value.name
  realm_roles  = [for role in each.value.roles : role.name if role.client == null]
  client_roles = local.group_client_roles[each.key]
}

module "group_depth_3" {
  source = "../group"

  for_each = local.groups_depth_3

  realm        = keycloak_realm.default
  parent_id    = module.group_depth_2[each.value.parent].id
  name         = each.value.name
  realm_roles  = [for role in each.value.roles : role.name if role.client == null]
  client_roles = local.group_client_roles[each.key]
}

module "group_depth_4" {
  source = "../group"

  for_each = local.groups_depth_4

  realm        = keycloak_realm.default
  parent_id    = module.group_depth_3[each.value.parent].id
  name         = each.value.name
  realm_roles  = [for role in each.value.roles : role.name if role.client == null]
  client_roles = local.group_client_roles[each.key]
}

moved {
  from = module.group
  to   = module.group_depth_0
}
