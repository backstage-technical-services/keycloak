output "id" {
  value = keycloak_realm.default.id
}

output "clients" {
  value = local.clients
}

output "groups" {
  value = {
    for path, group in merge(
      module.group_depth_0,
      module.group_depth_1,
      module.group_depth_2,
      module.group_depth_3,
      module.group_depth_4,
    ) : path => group.id
  }
}
