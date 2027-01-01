import KeycloakAdminClient from '@keycloak/keycloak-admin-client'
import { describe, expect, it } from 'vitest'

import { getAuthenticatedAdmin } from './lib/admin-client.js'
import { decodeJwtPayload, postForm, tokenEndpoint } from './lib/oidc.js'
import { buildTestMatrix, clientsAllowing, expectsClientAccess } from './lib/realm-config.js'

const BUILTIN_DEFAULT_SCOPES = ['acr', 'basic', 'email', 'profile', 'roles', 'web-origins']
const BUILTIN_OPTIONAL_SCOPES = ['address', 'microprofile-jwt', 'offline_access', 'organization', 'phone']

const POLICY_TEST_CLIENTS = [
  { clientId: 'e2e-full-scope-confidential', publicClient: false, expectedFullScope: false },
  { clientId: 'e2e-full-scope-public', publicClient: true, expectedFullScope: true },
]

async function findClientUuid(realm: string, clientId: string): Promise<string> {
  const kc = await getAuthenticatedAdmin()
  const [client] = await kc.clients.find({ realm, clientId, max: 1 })
  if (client?.id === undefined) {
    throw new Error(`Client ${clientId} not found in realm ${realm}`)
  }
  return client.id
}

async function getClientCredentialsClaims(realm: string, clientId: string, scope?: string): Promise<unknown> {
  const kc = await getAuthenticatedAdmin()
  const { value: secret } = await kc.clients.getClientSecret({ realm, id: await findClientUuid(realm, clientId) })
  if (secret === undefined) {
    throw new Error(`Client ${clientId} has no secret`)
  }

  const { status, json } = await postForm(tokenEndpoint(realm), {
    grant_type: 'client_credentials',
    client_id: clientId,
    client_secret: secret,
    ...(scope === undefined ? {} : { scope }),
  })
  expect(status, JSON.stringify(json)).toBe(200)
  expect(typeof json?.access_token).toBe('string')
  return decodeJwtPayload(String(json?.access_token))
}

describe.each(buildTestMatrix())('clients $realm', ({ realm, config }) => {
  const clients = config.clients ?? []

  it.each(POLICY_TEST_CLIENTS)(
    'full scope policy leaves fullScopeAllowed $expectedFullScope on new client $clientId',
    async ({ clientId, publicClient, expectedFullScope }) => {
      const kc = await getAuthenticatedAdmin()
      for (const existing of await kc.clients.find({ realm, clientId })) {
        if (existing.id) {
          await kc.clients.del({ realm, id: existing.id })
        }
      }

      const { id } = await kc.clients.create({ realm, clientId, publicClient, fullScopeAllowed: true })
      try {
        expect((await kc.clients.findOne({ realm, id }))?.fullScopeAllowed).toBe(expectedFullScope)
        await kc.clients.update({ realm, id }, { fullScopeAllowed: true })
        expect((await kc.clients.findOne({ realm, id }))?.fullScopeAllowed).toBe(expectedFullScope)
      } finally {
        await kc.clients.del({ realm, id })
      }
    },
  )

  if (clients.length === 0) {
    it('has no clients in YAML', () => {
      expect(clients.length).toBe(0)
    })
    return
  }

  it.each(clients)('client $name matches YAML', async (expected) => {
    const kc = await getAuthenticatedAdmin()
    const found = await kc.clients.find({ realm, clientId: expected.name, max: 1 })
    expect(found.length).toBe(1)
    const client = found[0]!
    expect(client.clientId).toBe(expected.name)
    if (expected['display-name']) {
      expect(client.name).toBe(expected['display-name'])
    }
    expect(client.publicClient).toBe(!!expected.public)

    const flows = expected['auth-flows'] ?? {}
    expect(client.standardFlowEnabled).toBe(!!flows.standard)
    expect(client.implicitFlowEnabled).toBe(!!flows.implicit)
    expect(client.serviceAccountsEnabled).toBe(!!flows['client-credentials'])
    expect(client.directAccessGrantsEnabled).toBe(!!flows['direct-access-grants'])
    // Keycloak may omit this field when false (undefined) instead of false.
    expect(!!(client as Record<string, unknown>).oauth2DeviceAuthorizationGrantEnabled).toBe(
      !!flows['oauth-device-authorization'],
    )

    expect([...(client.redirectUris ?? [])].sort()).toEqual(
      [...(expected['redirect-urls'] ?? [])].sort(),
    )
    const logoutUris = client.attributes?.['post.logout.redirect.uris'] as string | undefined
    expect((logoutUris ? logoutUris.split('##') : []).sort()).toEqual(
      [...(expected['logout-redirect-urls'] ?? [])].sort(),
    )
    expect(client.attributes?.['backchannel.logout.url'] || undefined).toBe(expected['backchannel-logout-url'])
    expect(client.webOrigins).toEqual(
      flows.standard || flows.implicit || flows['direct-access-grants'] ? ['+'] : [],
    )

    const roles = await kc.clients.listRoles({ realm, id: client.id! })
    const roleNames = roles.map((r) => r.name)
    if (expectsClientAccess(config, expected)) {
      expect(roleNames).toContain('client-access')
    } else {
      expect(roleNames).not.toContain('client-access')
    }
    for (const role of expected.roles ?? []) {
      expect(roleNames).toContain(role.name)
    }
  })

  it.each(clients)('client $name has full scope off and its own audience', async (expected) => {
    const kc = await getAuthenticatedAdmin()
    const id = await findClientUuid(realm, expected.name)
    expect((await kc.clients.findOne({ realm, id }))?.fullScopeAllowed).toBe(false)

    expect(await kc.clients.listProtocolMappers({ realm, id })).toContainEqual(
      expect.objectContaining({
        name: `${expected.name} audience`,
        protocolMapper: 'oidc-audience-mapper',
        config: expect.objectContaining({
          'included.client.audience': expected.name,
          'access.token.claim': 'true',
          'id.token.claim': 'false',
        }),
      }),
    )
  })

  const withServiceAccountRoles = clients.filter(
    (c) => c['auth-flows']?.['client-credentials'] && (c['service-account-roles'] ?? []).length > 0,
  )
  if (withServiceAccountRoles.length > 0) {
    it.each(withServiceAccountRoles)('client $name service account has its roles', async (expected) => {
      const kc = await getAuthenticatedAdmin()
      const [client] = await kc.clients.find({ realm, clientId: expected.name, max: 1 })
      const serviceAccount = await kc.clients.getServiceAccountUser({ realm, id: client!.id! })

      for (const role of expected['service-account-roles'] ?? []) {
        const [roleClient] = await kc.clients.find({ realm, clientId: role.client, max: 1 })
        expect(roleClient?.id, role.client).toBeDefined()
        const mapped = await kc.users.listClientRoleMappings({
          realm,
          id: serviceAccount.id!,
          clientUniqueId: roleClient!.id!,
        })
        expect(mapped.map((r) => r.name)).toContain(role.name)
      }
    })

    it.each(withServiceAccountRoles)(
      'client $name has its service account roles in scope and in its token',
      async (expected) => {
        const kc = await getAuthenticatedAdmin()
        const id = await findClientUuid(realm, expected.name)
        const roles = expected['service-account-roles'] ?? []

        for (const role of roles) {
          const scoped = await kc.clients.listClientScopeMappings({
            realm,
            id,
            client: await findClientUuid(realm, role.client),
          })
          expect(scoped.map((scopedRole) => scopedRole.name)).toContain(role.name)
        }

        const claims = await getClientCredentialsClaims(realm, expected.name)
        for (const role of roles) {
          expect(claims).toMatchObject({
            resource_access: { [role.client]: { roles: expect.arrayContaining([role.name]) } },
          })
        }
      },
    )
  }

  const withMappers = clients.filter((client) => (client.mappers ?? []).length > 0)
  if (withMappers.length > 0) {
    it.each(withMappers)('client $name has its mappers', async (expected) => {
      const kc = await getAuthenticatedAdmin()
      const mappers = await kc.clients.listProtocolMappers({ realm, id: await findClientUuid(realm, expected.name) })

      for (const mapper of expected.mappers ?? []) {
        const includeIn = {
          'access.token.claim': String(mapper['include-in']?.['access-token'] ?? true),
          'id.token.claim': String(mapper['include-in']?.['id-token'] ?? true),
          'userinfo.token.claim': String(mapper['include-in']?.userinfo ?? true),
          'introspection.token.claim': String(mapper['include-in']?.introspection ?? true),
        }

        if (mapper.type === 'client-roles') {
          expect(mappers).toContainEqual(
            expect.objectContaining({
              name: `${expected.name} roles`,
              protocolMapper: 'oidc-usermodel-client-role-mapper',
              config: expect.objectContaining({
                'claim.name': mapper.claim,
                multivalued: 'true',
                'usermodel.clientRoleMapping.clientId': expected.name,
                ...includeIn,
              }),
            }),
          )
        } else {
          expect(mappers).toContainEqual(
            expect.objectContaining({
              name: `${expected.name} ${mapper.claim}`,
              protocolMapper: 'oidc-hardcoded-claim-mapper',
              config: expect.objectContaining({
                'claim.name': mapper.claim,
                'claim.value': mapper.value,
                'jsonType.label': mapper['value-type'] ?? 'String',
                ...includeIn,
              }),
            }),
          )
        }
      }
    })
  }

  const withAudiences = clients.filter((client) => (client.audience?.['allowed-clients'] ?? []).length > 0)
  if (withAudiences.length > 0) {
    it.each(withAudiences)('client $name has audience and roles scopes', async (expected) => {
      const kc = await getAuthenticatedAdmin()
      const clientUuid = await findClientUuid(realm, expected.name)

      const audienceScope = await kc.clientScopes.findOneByName({ realm, name: `audience:${expected.name}` })
      if (audienceScope?.id === undefined) {
        throw new Error(`Client scope audience:${expected.name} not found in realm ${realm}`)
      }
      expect(await kc.clientScopes.listProtocolMappers({ realm, id: audienceScope.id })).toContainEqual(
        expect.objectContaining({
          protocolMapper: 'oidc-audience-mapper',
          config: expect.objectContaining({
            'included.client.audience': expected.name,
            'access.token.claim': 'true',
            'id.token.claim': 'false',
          }),
        }),
      )
      expect(
        await kc.clientScopes.listClientScopeMappings({ realm, id: audienceScope.id, client: clientUuid }),
      ).toEqual([])

      const rolesScope = await kc.clientScopes.findOneByName({ realm, name: `roles:${expected.name}` })
      if (rolesScope?.id === undefined) {
        throw new Error(`Client scope roles:${expected.name} not found in realm ${realm}`)
      }
      const rolesScopeMappers = await kc.clientScopes.listProtocolMappers({ realm, id: rolesScope.id })
      expect(rolesScopeMappers).toContainEqual(
        expect.objectContaining({
          name: 'realm roles',
          protocolMapper: 'oidc-usermodel-realm-role-mapper',
          config: expect.objectContaining({
            'claim.name': 'realm_access.roles',
            'access.token.claim': 'true',
            'id.token.claim': 'true',
            'userinfo.token.claim': 'true',
          }),
        }),
      )
      expect(rolesScopeMappers).toContainEqual(
        expect.objectContaining({
          name: 'client roles',
          protocolMapper: 'oidc-usermodel-client-role-mapper',
          config: expect.objectContaining({
            'claim.name': `resource_access.${expected.name}.roles`,
            'usermodel.clientRoleMapping.clientId': expected.name,
            'access.token.claim': 'true',
            'id.token.claim': 'true',
            'userinfo.token.claim': 'true',
          }),
        }),
      )
      for (const mapper of expected.mappers ?? []) {
        if (mapper.type === 'client-roles') {
          expect(rolesScopeMappers).toContainEqual(
            expect.objectContaining({
              name: `${expected.name} roles`,
              protocolMapper: 'oidc-usermodel-client-role-mapper',
              config: expect.objectContaining({
                'claim.name': mapper.claim,
                'usermodel.clientRoleMapping.clientId': expected.name,
              }),
            }),
          )
        } else {
          expect(rolesScopeMappers).toContainEqual(
            expect.objectContaining({
              name: `${expected.name} ${mapper.claim}`,
              protocolMapper: 'oidc-hardcoded-claim-mapper',
              config: expect.objectContaining({
                'claim.name': mapper.claim,
                'claim.value': mapper.value,
              }),
            }),
          )
        }
      }
      const scopedRoles = await kc.clientScopes.listClientScopeMappings({
        realm,
        id: rolesScope.id,
        client: clientUuid,
      })
      expect(scopedRoles.map((role) => role.name).sort()).toEqual(
        [
          ...(expected.roles ?? []).map((role) => role.name),
          ...(expectsClientAccess(config, expected) ? ['client-access'] : []),
        ].sort(),
      )
    })
  }

  it.each(clients)('client $name has the built-in client scopes and the audiences it is allowed', async (expected) => {
    const kc = await getAuthenticatedAdmin()
    const id = await findClientUuid(realm, expected.name)
    const audienceScopes = clientsAllowing(config, expected.name).flatMap((audience) => [
      `audience:${audience}`,
      `roles:${audience}`,
    ])
    const hasServiceAccount = !!expected['auth-flows']?.['client-credentials']

    const optionalScopes = await kc.clients.listOptionalClientScopes({ realm, id })
    expect(optionalScopes.map((scope) => scope.name).sort()).toEqual(
      [...BUILTIN_OPTIONAL_SCOPES, ...audienceScopes].sort(),
    )
    const defaultScopes = await kc.clients.listDefaultClientScopes({ realm, id })
    expect(defaultScopes.map((scope) => scope.name).sort()).toEqual(
      [...BUILTIN_DEFAULT_SCOPES, ...(hasServiceAccount ? ['service_account'] : [])].sort(),
    )
  })

  const allowedClientsWithServiceAccounts = clients.filter(
    (client) => client['auth-flows']?.['client-credentials'] && clientsAllowing(config, client.name).length > 0,
  )
  if (allowedClientsWithServiceAccounts.length > 0) {
    it.each(allowedClientsWithServiceAccounts)('client $name gets the audiences it requests', async (expected) => {
      const audiences = clientsAllowing(config, expected.name)
      const audienceScopes = audiences.flatMap((audience) => [`audience:${audience}`, `roles:${audience}`])

      const claims = await getClientCredentialsClaims(realm, expected.name, audienceScopes.join(' '))
      expect(claims).toMatchObject({ aud: expect.arrayContaining(audiences) })
    })
  }

  const withHardcodedClaims = clients.filter((client) =>
    (client.mappers ?? []).some((mapper) => mapper.type === 'hardcoded-claim'),
  )
  if (withHardcodedClaims.length > 0) {
    it.each(withHardcodedClaims)(
      'client $name tokens carry its hardcoded claims',
      async (expected) => {
        const kc = await getAuthenticatedAdmin()
        const [user] = await kc.users.find({ realm, username: 'ldap_user', exact: true })
        if (user?.id === undefined) {
          throw new Error(`User ldap_user not found in realm ${realm}`)
        }

        // evaluateGenerate*Token uses the admin client's configured realm (master by default),
        // so create a realm-scoped client that reuses the master admin token.
        const realmClient = new KeycloakAdminClient({ baseUrl: kc.baseUrl, realmName: realm })
        realmClient.registerTokenProvider({ getAccessToken: () => kc.getAccessToken() })

        const id = await findClientUuid(realm, expected.name)

        const idToken = await realmClient.clients.evaluateGenerateIdToken({
          id,
          scope: 'openid',
          userId: user.id,
        })
        const accessToken = await realmClient.clients.evaluateGenerateAccessToken({
          id,
          scope: 'openid',
          userId: user.id,
          audience: '',
        })

        for (const mapper of expected.mappers ?? []) {
          if (mapper.type !== 'hardcoded-claim') {
            continue
          }
          const raw = mapper.value ?? ''
          const value =
            mapper['value-type'] === 'JSON'
              ? JSON.parse(raw)
              : mapper['value-type'] === 'boolean'
                ? raw === 'true'
                : mapper['value-type'] === 'int' || mapper['value-type'] === 'long'
                  ? Number(raw)
                  : raw

          if (mapper['include-in']?.['id-token'] ?? true) {
            expect(idToken[mapper.claim]).toEqual(value)
          } else {
            expect(idToken[mapper.claim]).toBeUndefined()
          }
          if (mapper['include-in']?.['access-token'] ?? true) {
            expect(accessToken[mapper.claim]).toEqual(value)
          } else {
            expect(accessToken[mapper.claim]).toBeUndefined()
          }
        }
      },
    )
  }
})
