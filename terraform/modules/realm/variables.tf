terraform {
  required_providers {
    keycloak = {
      source  = "keycloak/keycloak"
      version = ">= 5.11.0"
    }
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

variable "name" {
  type        = string
  description = "The ID of the realm."
}

variable "ssl_required" {
  type    = string
  default = "external"

  validation {
    condition     = contains(["none", "external", "all"], var.ssl_required)
    error_message = "The value of var.ssl_required must be one of: none, external, all."
  }
}

variable "smtp" {
  type = object({
    host     = string
    port     = number
    starttls = optional(bool, false)
    username = optional(string)
    password = optional(string)
  })
}

variable "config" {
  type = object({
    display-name        = string
    default-access-mode = optional(string, "open")

    tokens = object({
      access-lifespan = string
    })

    auth = optional(object({
      enable-flows = optional(bool, true)
    }), {})

    federation = optional(object({
      read-only = optional(bool, false)
    }), {})

    groups = optional(list(object({
      name  = string
      roles = optional(list(object({ name = string, client = optional(string) })), [])
      groups = optional(list(object({
        name  = string
        roles = optional(list(object({ name = string, client = optional(string) })), [])
        groups = optional(list(object({
          name  = string
          roles = optional(list(object({ name = string, client = optional(string) })), [])
          groups = optional(list(object({
            name  = string
            roles = optional(list(object({ name = string, client = optional(string) })), [])
            groups = optional(list(object({
              name  = string
              roles = optional(list(object({ name = string, client = optional(string) })), [])
            })), [])
          })), [])
        })), [])
      })), [])
    })), [])

    clients = optional(list(object({
      name         = string
      display-name = optional(string)
      public       = optional(bool, false)
      access-mode  = optional(string)
      auth-flows = optional(object({
        standard                   = optional(bool, false)
        implicit                   = optional(bool, false)
        client-credentials         = optional(bool, false)
        direct-access-grants       = optional(bool, false)
        oauth-device-authorization = optional(bool, false)
      }), {})
      redirect-urls          = optional(list(string), [])
      logout-redirect-urls   = optional(list(string), [])
      backchannel-logout-url = optional(string)
      roles = optional(list(object({
        name        = string
        description = optional(string)
      })), [])
      service-account-roles = optional(list(object({
        name   = string
        client = string
      })), [])
      audience = optional(object({
        allowed-clients = optional(list(string), [])
      }), {})
      mappers = optional(list(object({
        type       = string
        claim      = string
        value      = optional(string)
        value-type = optional(string, "String")
        include-in = optional(object({
          access-token  = optional(bool, true)
          id-token      = optional(bool, true)
          userinfo      = optional(bool, true)
          introspection = optional(bool, true)
        }), {})
      })), [])
    })), [])
  })

  validation {
    condition = (
      contains(["open", "restricted"], var.config["default-access-mode"]) ||
      contains([for group in var.config.groups : group.name], var.config["default-access-mode"])
    )
    error_message = "The `default-access-mode` value must be open, restricted, or a group declared in groups."
  }

  validation {
    condition = alltrue([
      for client in var.config.clients :
      client["access-mode"] == null ||
      contains(["open", "restricted"], client["access-mode"]) ||
      contains([for group in var.config.groups : group.name], client["access-mode"])
    ])
    error_message = "Each client `access-mode` must be open, restricted, a group declared in groups, or omitted."
  }

  validation {
    condition     = alltrue([for group in var.config.groups : !contains(["open", "restricted", "LDAP"], group.name)])
    error_message = "The group names open, restricted and LDAP are reserved."
  }

  validation {
    condition = alltrue(flatten([
      for client in var.config.clients : [
        for allowed_client in client.audience["allowed-clients"] :
        allowed_client != client.name && contains([for other in var.config.clients : other.name], allowed_client)
      ]
    ]))
    error_message = "Each client's `audience.allowed-clients` must only list other clients declared in clients."
  }

  validation {
    condition     = alltrue(flatten([for client in var.config.clients : [for mapper in client.mappers : contains(["client-roles", "hardcoded-claim"], mapper.type)]]))
    error_message = "Each mapper `type` must be client-roles or hardcoded-claim."
  }

  validation {
    condition = alltrue([
      for client in var.config.clients :
      length([for mapper in client.mappers : mapper if mapper.type == "client-roles"]) <= 1
    ])
    error_message = "Each client can have at most one client-roles mapper."
  }

  validation {
    condition = alltrue(flatten([
      for client in var.config.clients : [
        for mapper in client.mappers :
        mapper.type != "hardcoded-claim" || mapper.value != null
      ]
    ]))
    error_message = "Each hardcoded-claim mapper must set `value`."
  }

  validation {
    condition = alltrue(flatten([
      for client in var.config.clients : [
        for mapper in client.mappers :
        mapper.type != "hardcoded-claim" || contains(["String", "JSON", "long", "int", "boolean"], mapper["value-type"])
      ]
    ]))
    error_message = "Each hardcoded-claim mapper `value-type` must be String, JSON, long, int or boolean."
  }

  validation {
    condition = alltrue(flatten([
      for client in var.config.clients : [
        for claim in distinct([for mapper in client.mappers : mapper.claim if mapper.type == "hardcoded-claim"]) :
        length([for mapper in client.mappers : mapper if mapper.type == "hardcoded-claim" && mapper.claim == claim]) <= 1
      ]
    ]))
    error_message = "Each client can have at most one hardcoded-claim mapper per claim."
  }

  validation {
    condition = alltrue([
      for client in var.config.clients :
      length(distinct(concat(
        ["audience"],
        [for mapper in client.mappers : mapper.type == "client-roles" ? "roles" : mapper.claim]
      ))) == 1 + length(client.mappers)
    ])
    error_message = "Each client's mappers must have unique names: a hardcoded-claim mapper cannot use the claim `audience`, or `roles` alongside a client-roles mapper."
  }
}
