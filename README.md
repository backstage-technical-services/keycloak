# Backstage Keycloak

The Keycloak image (with the BTS login theme and extensions) and the Terraform that configures the `prod` and
`nonprod` realms.

## Configuring a realm

Each realm is configured by a YAML file in [`realms/`](realms):

| Realm     | Config                                     | Terraform root                                     |
|-----------|--------------------------------------------|----------------------------------------------------|
| `prod`    | [`realms/prod.yaml`](realms/prod.yaml)       | [`terraform/realms/prod`](terraform/realms/prod)       |
| `nonprod` | [`realms/nonprod.yaml`](realms/nonprod.yaml) | [`terraform/realms/nonprod`](terraform/realms/nonprod) |

The realms are configured independently, so a change to one realm's file doesn't affect the other. The files are
validated against [`schemas/realm.json`](schemas/realm.json), which editors with YAML language support will pick up
for autocompletion and inline docs.

Opening a pull request plans the affected realms and posts the plan as a comment; merging it applies them. This needs
AWS access, so pull requests must come from a branch in this repository rather than a fork.

### Adding a client

```yaml
clients:
  - name: my-app                 # the client ID
    display-name: My App
    access-mode: restricted      # optional; see below
    auth-flows:
      standard: true             # authorization code
      client-credentials: true   # enables the service account
    redirect-urls:
      - https://my-app.bts-crew.com/*
    logout-redirect-urls:
      - https://my-app.bts-crew.com/*
    backchannel-logout-url: https://my-app.bts-crew.com/backchannel-logout  # optional; see below
    roles:                       # optional client roles
      - name: admin
    service-account-roles:       # optional; requires client-credentials
      - client: realm-management
        name: view-users
    audience:                    # optional; see below
      allowed-clients:
        - other-app
    mappers:                     # optional; see below
      - type: client-roles
        claim: roles
        include-in:
          introspection: false
      - type: hardcoded-claim
        claim: groups
        value: SSO Users
        value-type: String       # optional; defaults to String
```

`access-mode` controls who can log in to the client:

- `open` (the default): anyone with an account.
- `restricted`: only users who have the client's `client-access` role.
- the name of a top-level group in the same file: as `restricted`, and members of that group are given `client-access`.

Full scope is disabled, so a client's tokens only carry its own roles, its `service-account-roles`, and roles mapped to
the client scopes it gets (eg the `offline_access` realm role when it requests the `offline_access` scope). A client
policy also turns full scope off for any confidential client created or saved in Keycloak. The realm and client role
claims (`realm_access` and `resource_access`) are added to the ID token and userinfo response as well as the access
token.

Each client's access tokens include its own client ID as an audience. `audience.allowed-clients` lists other clients
that can get tokens for this one. They request the `audience:<client ID>` scope to add this client to the token's
`aud` claim, and the `roles:<client ID>` scope to add the user's roles for this client to `resource_access` (eg
`scope=openid audience:my-app roles:my-app`). Keycloak only applies `roles:<client ID>` for users who have at least
one of those roles. A token requested with `roles:<client ID>` is a token for that client, so it carries that client's
roles in place of the requesting client's own.

`mappers` adds protocol mappers to the client's dedicated scope. There are two types:

- `client-roles` adds the client's own roles to `claim` through a mapper named `<client ID> roles` (at most one per
  client).
- `hardcoded-claim` adds `claim` with the fixed `value` through a mapper named `<client ID> <claim>` (at most one per
  claim). `value-type` sets the claim's JSON type (`String`, `JSON`, `long`, `int` or `boolean`) and defaults to
  `String`.

`include-in` chooses where the claim is included (`access-token`, `id-token`, `userinfo` and `introspection`), and each
defaults to `true`. If the client has `audience.allowed-clients`, its mappers are also added to its `roles:<client ID>`
scope, so tokens requested for it carry the same claims.

`backchannel-logout-url` is where Keycloak sends a logout token when someone logs out or an admin ends their session,
so the client can end its own session for them.

### Adding a group

```yaml
groups:
  - name: My Group
    roles:
      - client: my-app           # a client in this file, or eg realm-management
        name: admin
    groups:                      # optional nested groups, up to 4 deep
      - name: My Nested Group
        roles:
          - client: my-app
            name: editor
```

Members of a nested group also get the roles of every group above it.

### Realm-specific Terraform

Anything that can't be expressed in the YAML can be added as Terraform alongside the `module "realm"` call in the
realm's root. The module outputs the realm `id`, the `clients` (IDs and role IDs) and the `groups` (IDs, keyed by path, eg
`My Group/My Nested Group`).

To run Terraform locally (requires the `backstage` AWS profile):

```bash
terraform -chdir=terraform/realms/nonprod init
terraform -chdir=terraform/realms/nonprod plan
```

## Deploying

Merging a change to the [`Dockerfile`](Dockerfile) or [`theme`](theme) builds the image for `amd64` and `arm64` and
pushes it to the `backstage-keycloak` ECR repository, tagged `<Keycloak version>-<short commit SHA>` (eg
`26.3.0-abc1234`). The workflow then sets the new tag in
[eks-k8s](https://github.com/backstage-technical-services/eks-k8s)'s `services/keycloak/kustomization.yaml` and pushes
it to `main`, where Argo CD deploys it. It pushes with a deploy key on eks-k8s, whose private key is the
`EKS_K8S_DEPLOY_KEY` Actions secret.

## Tests

The [E2E test suite](test-suite) builds the Keycloak image, runs it with Postgres, OpenLDAP, MailDev and an SSM
emulator, applies every realm root to it, then checks the result with Vitest. It runs on pull requests that change the
image or the Terraform.

```bash
yarn --cwd test-suite install
yarn --cwd test-suite setup
yarn --cwd test-suite test
yarn --cwd test-suite cleanup
```

## Running locally

```bash
docker compose up
```

Keycloak is available at http://localhost:8081 (admin/admin).
