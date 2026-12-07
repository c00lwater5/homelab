# User onboarding

Users live in **Kanidm** (`https://auth.mukhtaar.org`). Apps that support single
sign-on reach Kanidm through **Dex** (`https://dex.mukhtaar.org`), so a single
Kanidm account signs in to Grafana, Gitea and, through Gitea, Woodpecker.
Some apps keep their own accounts; see [Per-app access](#per-app-access).

```mermaid
flowchart LR
  admin[Admin] -- kanidm CLI --> kanidm[Kanidm]
  kanidm -- reset link --> user[User]
  user -- sets passkey / password --> kanidm
  user -- "Sign in with Dex" --> app[Grafana / Gitea]
  app --> dex[Dex] --> kanidm
```

!!! warning "Group membership decides access"

    Dex is Kanidm's only OAuth2 client, and its scope map only admits members of
    the **`editor`** group. A person outside `editor` gets **Access Denied** at
    every SSO login. Grafana makes `editor` members **Admin** (the role is
    re-checked at every login), so today every SSO user is a Grafana admin.

=== "For the user"

    Send the admin:

    - [ ] Full name (`John Doe`)
    - [ ] Username, lowercase, no spaces (`johndoe`)
    - [ ] Email address

    Then:

    1. Open the one-time link the admin sends you, or scan its QR code.
    2. Add a credential:
        - **Passkey** (recommended): a security key, or your phone or laptop's built-in authenticator, or
        - **Password + TOTP**: the password needs **at least 10 characters**, and you add an authenticator app code.
    3. Click **Save changes**. Nothing is stored until you do.
    4. Sign in to an app, for example `https://grafana.mukhtaar.org` → **Sign in with Dex**.

    Optional:

    - A password manager, for app-local accounts (Jellyfin, Paperless, Actual Budget).
    - A [Matrix client](https://matrix.org/ecosystem/clients/), or use `https://chat.mukhtaar.org`.
    - WireGuard or Tailscale for access from outside the LAN (see [VPN setup](vpn-setup.md)).
    - For technical users: [Nix](https://nixos.org/download) and [direnv](https://direnv.net), for the development shell.

=== "For the admin"

    See the full procedure below.

## 1. Prerequisites (admin)

Work from the repository root, inside the development shell (`nix develop`,
or automatically with direnv). It provides `kubectl` and the `kanidm` CLI.

```sh
export KUBECONFIG=$PWD/metal/kubeconfig.yaml
```

Log in to Kanidm as **`idm_admin`**, the account that manages people and groups.
`admin` gets `403` on people and OAuth2 clients, so don't use it for this.

```sh
kanidm login --url https://auth.mukhtaar.org --name idm_admin
```

The login prompts for a password, so run it in a real terminal. The session
token is cached in `~/.cache/kanidm_tokens` and lasts a few hours. If you don't
know the `idm_admin` password, reset it, which prints a new one:

```sh
./scripts/kanidm-reset-password idm_admin
```

!!! tip "Use a private window for the admin account"

    If your browser is signed in to Kanidm as `idm_admin`, SSO logins in that
    browser use `idm_admin`, which isn't in `editor`, and fail with *Access Denied*.
    Sign out at `https://auth.mukhtaar.org`, or use a private window.

## 2. Create the person

The quick way is the script, which runs the four commands below:

```sh
./scripts/onboard-user johndoe "John Doe" johndoe@example.com
```

The same steps by hand, for when you need to change one of them:

```sh
K="--url https://auth.mukhtaar.org --name idm_admin"

# 1. Create the person (username, display name)
kanidm person create johndoe "John Doe" $K

# 2. Set the email address (Grafana and Gitea use it)
kanidm person update johndoe --mail johndoe@example.com $K

# 3. Allow SSO sign-in
kanidm group add-members editor johndoe $K

# 4. Make a credential reset link (valid for 1 hour by default; --ttl sets
#    the lifetime in seconds, here 24 hours)
kanidm person credential create-reset-token johndoe --ttl 86400 $K
```

The last command prints a URL and a QR code. Send the link **privately**,
because whoever opens it first sets the credentials.

Check the result:

```sh
kanidm person get johndoe $K
kanidm group list-members editor $K
```

## 3. The user sets up credentials

The user opens the link and adds a passkey, or a password (10+ characters) and
TOTP, then clicks **Save changes**. If they report *invalid credential state*,
nothing was saved: create a new reset link and try again.

## 4. First sign-in to each app

| App | URL | How |
| --- | --- | --- |
| Grafana | `https://grafana.mukhtaar.org` | **Sign in with Dex**. The account is created automatically; `editor` → Admin, otherwise Viewer. |
| Gitea | `https://git.mukhtaar.org` | **Sign in with Dex**. On the first login Gitea asks you to finish registration (choose a username) or link an existing local account. |
| Woodpecker CI | `https://ci.mukhtaar.org` | **Login** → authorise with Gitea (so sign in to Gitea first). |
| Argo CD | `https://argocd.mukhtaar.org` | No SSO: admin only, password from `./scripts/argocd-admin-password`. |

## Per-app access

These apps don't use SSO. Create their accounts separately:

| App | How to add a user |
| --- | --- |
| **Matrix** (`chat.mukhtaar.org`) | Registration is disabled. Create the account on the server: `kubectl -n matrix exec -it deploy/matrix-dendrite -- /usr/bin/create-account --config /etc/dendrite/dendrite.yaml -username johndoe` (prompts for the password; add `-admin` for a server admin). The user ID is `@johndoe:matrix.mukhtaar.org`. |
| **Jellyfin** | Dashboard → Users → **+** (as a Jellyfin administrator). |
| **Paperless** | Admin is `admin`, password in the `paperless.admin` global secret. Add others under Settings → Users & Groups. |
| **Actual Budget** | One server password, set on first visit. Share it only with people who should see the budget. |
| **Zot registry** | No authentication yet: anyone on the LAN can push and pull. |
| **WireGuard** | One peer per device: `./scripts/get-wireguard-config <peer>` shows its QR code and config (needs the WireGuard app running with its private key). |
| **Tailscale** | Invite the user to your tailnet from the Tailscale admin console. |

## Managing users later

```sh
K="--url https://auth.mukhtaar.org --name idm_admin"

# New reset link (lost passkey, new device, forgotten password)
kanidm person credential create-reset-token johndoe $K

# Remove SSO access but keep the account
kanidm group remove-members editor johndoe $K

# Lock the account immediately
kanidm person validity expire-at johndoe now $K

# Delete the account
kanidm person delete johndoe $K
```

Removing someone from Kanidm stops new SSO logins only. Also remove or disable
them in Gitea (Site Administration → User Accounts), Grafana (Administration →
Users), and any app-local account, and delete their WireGuard peer.

## Adding a new group or SSO app

`scripts/hacks` creates the `editor` group and the `dex` OAuth2 client on first
install. For a finer split (for example read-only viewers):

1. `kanidm group create viewer $K`, then add people to it.
2. Add the group to Dex's scope map:
   `kanidm system oauth2 update-scope-map dex viewer openid profile email groups $K`.
3. Map it in the app, for example Grafana's `role_attribute_path` in
   `platform/grafana/values.yaml`. Kanidm sends groups as `name@auth.mukhtaar.org`,
   so match both forms, as the existing rule does.

For a new app that speaks OIDC, add a `staticClients` entry in
`platform/dex/values.yaml` with a generated secret (add it to
`platform/global-secrets/files/secret-generator/config.yaml` and read it with an
ExternalSecret) rather than creating another Kanidm client.

!!! note "Kanidm upgrades"

    Every OAuth2 client in Kanidm must have strict redirect URLs, or newer Kanidm
    versions refuse to start (`enable-strict-redirect-url` +
    `add-redirect-url`). `scripts/hacks` doesn't set this, so after creating a
    client by hand, run:
    `kanidm system oauth2 enable-strict-redirect-url <client> $K`.
