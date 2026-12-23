# Fly.io Tuwunel (Matrix) OpenTofu root

This root manages the live Tuwunel Matrix homeserver on Fly.io and its
Cloudflare DNS records:

- Fly app `swans-matrix` (org slug `personal`, API org slug `tao-hansen`)
- Fly volume `tuwunel_data` (`vol_v390l2w0y7go07xv`, 3 GB, `fra`, attached to
  the machine at `/data`)
- Fly machine `lustrous-feather-1225` (`68397e1f017998`): shared-cpu-1x 512 MB,
  `ghcr.io/matrix-construct/tuwunel:latest`, process group `app`
- Fly TLS certificate for `matrix.swans.quest`
- Fly shared IPv4 `66.241.124.94` and dedicated IPv6
  `2a09:8280:1::26a:6e13:0`
- Cloudflare DNS records `matrix.swans.quest` A/AAAA in zone `swans.quest`
  (DNS only, not proxied)

## Identity and database layout

- Matrix `server_name`: `swans.quest` (root domain). Users are
  `@name:swans.quest`; the client-server API remains at
  `https://matrix.swans.quest`.
- Canonical Tuwunel config: `terraform/fly-tuwunel/seed/tuwunel.toml`.
- `terraform/fly-tuwunel/fly.toml` is a reference copy only; OpenTofu does
  not apply it.
- Live Tuwunel config on the volume: `/data/tuwunel.toml`. Keep it in sync
  with the repo copy through the temporary BusyBox volume sync below. Do not
  update it through an OpenTofu `fly_machine` update.
- Active RocksDB database: `/data/db-swans-quest` (fresh database created for
  the `swans.quest` server name).
- Old database: `/data/db` is preserved untouched as an archive from the
  previous `matrix.swans.quest` server name. Tuwunel cannot reuse that database
  after a server-name change; do not delete or point `database_path` at it
  unless deliberately restoring the old identity.
- Previous live config backup:
  `/data/tuwunel.toml.matrix-swans-quest.bak`.
- Current accounts include `@tao:swans.quest` and `@nanna:swans.quest`
  (passwords in Bitwarden items `Matrix — tao:swans.quest` and
  `Matrix — nanna:swans.quest`).

Root-domain Matrix discovery is required for federation and clients because
the `server_name` is the root domain, while the API lives on the `matrix`
hostname. The `basilisk-cave` Cloudflare Worker serves
`https://swans.quest/.well-known/matrix/server` as
`{"m.server":"matrix.swans.quest:443"}` and
`https://swans.quest/.well-known/matrix/client` as
`{"m.homeserver":{"base_url":"https://matrix.swans.quest"}}`. That Worker is
not managed by this OpenTofu root.

It deliberately does **not** manage the Cloudflare Tunnel ingress config for
loving-kypris. That config has 14 ingress rules and the obsolete Matrix rule
has already been removed.

State is remote in Cloudflare R2 bucket `home-manager-tfstate`, key
`fly-tuwunel/terraform.tfstate`, using the S3 backend with
`use_lockfile = true` in `versions.tf`. `terraform.tfvars` is gitignored;
only `terraform.tfvars.example` is committed.

## Credentials

Never put credentials in `terraform.tfvars`, and never print them.

```bash
export FLY_API_TOKEN="$(~/.fly/bin/fly auth token)"
export CLOUDFLARE_API_KEY="$(gopass show -o tokens/cloudflare/api-key)"
export CLOUDFLARE_EMAIL="cloudflare@tao.mozmail.com"
export TF_VAR_tuwunel_registration_token="$(gopass show -o services/matrix/swans-quest/registration-token)"
```

The R2 state backend credentials live in gopass at
`tokens/cloudflare/r2-tfstate/access-key-id` and
`tokens/cloudflare/r2-tfstate/secret-access-key`. The `just tuwunel-tofu-*`
recipes load them through `scripts/tofu-r2.sh`; do not export or commit them
in OpenTofu files.

`TF_VAR_tuwunel_registration_token` supplies the sensitive OpenTofu variable
`tuwunel_registration_token`. Never write the token into `terraform.tfvars`,
state, or any repository file. The `fly_secret.registration_token` resource
uses `value_wo`, which OpenTofu never stores in plan or state. State stores only
the `sha256` value in `value_wo_version` as the rotation trigger.

The available Cloudflare credential in gopass is a legacy Global API Key for
`cloudflare@tao.mozmail.com`, not a scoped API token. The provider therefore
reads `CLOUDFLARE_API_KEY` + `CLOUDFLARE_EMAIL` instead of
`CLOUDFLARE_API_TOKEN`. `tokens/cloudflare/ai-gateway-api-key` lacks zone/DNS
permissions and is not usable here.

`terraform.tfvars` holds only non-secret values:

```hcl
fly_org_slug       = "personal"
fly_region         = "fra"
cloudflare_zone_id = "08558bc596193952839448573229ab61"
```

## Commands

Preferred entry points from the repository root:

```bash
just tuwunel-tofu-init
just tuwunel-tofu-fmt-check
just tuwunel-tofu-validate
just tuwunel-tofu-plan
just tuwunel-tofu-apply-secrets
just tuwunel-secrets-activate
just tuwunel-tofu-output matrix_url
just tuwunel-tofu-backup-state
just tuwunel-tofu-restore-state
```

Direct OpenTofu equivalents (the recipes use `scripts/tofu-r2.sh`, which
injects the R2 backend credentials and runs `nix run nixpkgs#opentofu`):

```bash
cd /home/worldofgeese/.config/home-manager
scripts/tofu-r2.sh terraform/fly-tuwunel init
scripts/tofu-r2.sh terraform/fly-tuwunel fmt -recursive
scripts/tofu-r2.sh terraform/fly-tuwunel fmt -check -recursive
scripts/tofu-r2.sh terraform/fly-tuwunel validate
scripts/tofu-r2.sh terraform/fly-tuwunel plan
```

`tofu plan` must be clean (no create/update/destroy) for the current state of
this root. There is no full `just tuwunel-tofu-apply` recipe because provider
0.3.8 can drop unmodeled live machine fields on apply. Use
`just tuwunel-tofu-apply-secrets` only for the five `fly_secret` resources; it
passes explicit `-target` flags for those resources and prompts for approval.
Review `tofu plan` and use the supported manual tooling described in **Provider
gaps and safety** below. Never run `fly deploy` (or other mutating `flyctl`
commands) concurrently
with OpenTofu; they mutate the same app/machine/volume behind Terraform's back.
If `flyctl` is used for a change, stop, let it finish, then re-run `tofu plan`
and reconcile state/config before any further OpenTofu work.

### Canonical Tuwunel config sync

`terraform/fly-tuwunel/seed/tuwunel.toml` is the canonical Tuwunel config and
`terraform/fly-tuwunel/fly.toml` is reference only. The live config is
`/data/tuwunel.toml` on the `tuwunel_data` volume. After editing the repo copy,
back up `/data/tuwunel.toml` and sync it with the temporary BusyBox volume
sync: stop the Tuwunel machine, temporarily boot that machine with the BusyBox
image and the same volume mount, write `/data/tuwunel.toml` with
`fly ssh sftp put` and `fly machine exec`, restore the Tuwunel image and machine
config, then start the machine. Verify the volume file hash matches the repo
copy. Do not use an OpenTofu `fly_machine` update for this; provider 0.3.8 can
drop unmodeled live fields.

## Registration and users

Token-gated registration is enabled on the live service. The policy is
token-only registration: guests are off, open registration is off, and the
first user does not receive server admin. The registration flow returns
`{"flows":[{"stages":["m.login.registration_token"]}]}`. Users register at
`https://matrix.swans.quest` with the token, for example from a Matrix client
that supports `m.login.registration_token`, or through the Matrix
client-server API.

OpenTofu manages all five Fly app secrets on `swans-matrix` with `fly_secret`
resources in `main.tf`:

- `TUWUNEL_REGISTRATION__ENABLE=true`
- `TUWUNEL_REGISTRATION__GRANT_ADMIN_TO_FIRST_USER=false`
- `TUWUNEL_REGISTRATION__GUESTS__ENABLE=false`
- `TUWUNEL_REGISTRATION__YES_I_AM_VERY_VERY_SURE_I_WANT_AN_OPEN_REGISTRATION_SERVER_PRONE_TO_ABUSE=false`
- `TUWUNEL_REGISTRATION__TOKEN` from `var.tuwunel_registration_token`

The token value is stored in gopass at
`services/matrix/swans-quest/registration-token`. Never print it.
`TUWUNEL_REGISTRATION__GRANT_ADMIN_TO_FIRST_USER=false` is critical. Without
it, Tuwunel grants server admin to the first ordinary registrant while the
admin room has one member. `TUWUNEL_REGISTRATION__GUESTS__ENABLE=false` and
the open-registration switch keep guest and open signup disabled.

Each `fly_secret` resource uses the write-only `value_wo` attribute. The value
never appears in plan, state, or the repository. `value_wo_version` is the
rotation trigger: the token uses `sha256(var.tuwunel_registration_token)`;
the literal boolean secrets use their literal value. Set
`TF_VAR_tuwunel_registration_token` in your shell before `tofu plan` or
`tofu apply`:

```bash
export TF_VAR_tuwunel_registration_token="$(gopass show -o services/matrix/swans-quest/registration-token)"
```

Share the token only with people granted access.

### Server admin

`@tao:swans.quest` is the Tuwunel server admin. It is a member of
`#admins:swans.quest` (`!WBzrFked73UQQ1aX30:swans.quest`) with power level 100.

Do not use `TUWUNEL_REGISTRATION__GRANT_ADMIN_TO_FIRST_USER` to promote an
existing account. Tuwunel applies that flag only to the first new registration,
and the flag is not retroactive.

To promote an existing local account when the server has zero admins, use the
one-time `[global.admin] execute` bootstrap:

1. Back up `/data/tuwunel.toml` to `/data/tuwunel.toml.pre-admin-bootstrap.bak`
   and record its SHA-256 hash.
2. Add this block to the live `/data/tuwunel.toml`:

   ```toml
   [global.admin]
   execute = ["users make-user-admin tao"]
   ```

3. Restart Tuwunel through the temporary BusyBox volume workflow. Tuwunel runs
   the command after startup and promotes the local account `tao`.
4. Confirm the log line `@tao:swans.quest has been granted admin privileges.`
   and confirm that `https://matrix.swans.quest/_matrix/client/versions`
   returns HTTP 200.
5. Log in as `@tao:swans.quest`. Resolve `#admins:swans.quest` and confirm
   that `/_matrix/client/v3/joined_rooms` contains
   `!WBzrFked73UQQ1aX30:swans.quest`. Log out.
6. Restore `/data/tuwunel.toml` from
   `/data/tuwunel.toml.pre-admin-bootstrap.bak` and remove the
   `[global.admin]` block. Restart Tuwunel.
7. Confirm that the live config SHA-256 hash matches
   `terraform/fly-tuwunel/seed/tuwunel.toml`, that `/_matrix/client/versions`
   returns HTTP 200, and that `@tao:swans.quest` remains in the admin room.
   Keep `/data/tuwunel.toml.pre-admin-bootstrap.bak` on the volume as the
   rollback backup.

Do not leave the `execute` line in the live config. With the default
`execute_errors_ignore = false`, a later command failure stops startup and can
cause a restart loop.

### Secret rotation and activation

A `fly_secret` create or update calls `POST /v1/apps/{app}/secrets`. Fly stages
the new value as a new app secrets version and does not restart existing
machines. This root does not set `fly_machine.min_secrets_version`, because
any `fly_machine` update with provider 0.3.8 can drop live fields that the
schema does not model.

Use this safe rotation path. Never print a secret value.

1. Store the new token in gopass at
   `services/matrix/swans-quest/registration-token`.
2. Export the four credentials from the **Credentials** section.
3. Run `just tuwunel-tofu-fmt-check`, `just tuwunel-tofu-validate`, and
   `just tuwunel-tofu-plan`. Review the plan.
4. Run `just tuwunel-tofu-apply-secrets`. The recipe targets only the five
   `fly_secret.*` resources, never runs `fly_machine`, and prompts for
   approval.
5. Run `just tuwunel-tofu-backup-state` to store the updated state in gopass.
6. Run `just tuwunel-secrets-activate`. The recipe checks the secret status,
   stops when no secret is staged, asks for confirmation, then runs
   `~/.fly/bin/fly secrets deploy -a swans-matrix`.
7. Run `just tuwunel-tofu-plan` again. The plan must show `No changes`.
8. Run `~/.fly/bin/fly secrets list -a swans-matrix` and confirm that every
   secret shows `Deployed`.

The installed flyctl v0.5.40 `fly secrets deploy` command applies staged secret
changes to Fly Launch-managed machines with their current configuration and
image, then restarts the running machines. The live machine
`lustrous-feather-1225` is Fly Launch-managed (its metadata includes
`fly_flyctl_deploy_update_id` and `fly_release_id`). `fly secrets list` shows
the `Staged`, `Partial`, or `Deployed` status for each secret. The
`tuwunel-secrets-activate` recipe uses this status as its guard.

The direct command sequence after a targeted OpenTofu apply is:

```bash
~/.fly/bin/fly secrets list -a swans-matrix
~/.fly/bin/fly secrets deploy -a swans-matrix
```

Do not run mutating `flyctl` commands concurrently with OpenTofu. After the
`flyctl` operation completes, run `tofu plan` and reconcile state or config
before further OpenTofu work. Do not change secrets only with `flyctl`: the
provider cannot compare secret values and uses `value_wo_version` as the
change trigger.

The server now runs on the fresh `/data/db-swans-quest` database under
`server_name = "swans.quest"`. Accounts from the previous
`matrix.swans.quest` database (for example `@basilisk:matrix.swans.quest` and
its game rooms) remain recoverable in the preserved `/data/db` archive but are
not active on the new database. Federation with `@tao:beeper.com` continues to
use the `https://matrix.swans.quest` API endpoint and requires the root-domain
well-known delegation above.

## Discovery (what is live and how it was found)

Read-only checks used to build this root (no secrets printed):

```bash
export FLY_API_TOKEN="$(~/.fly/bin/fly auth token)"
~/.fly/bin/fly apps show swans-matrix -a swans-matrix --json
~/.fly/bin/fly volumes list -a swans-matrix --json
~/.fly/bin/fly machine status 68397e1f017998 -a swans-matrix --json
~/.fly/bin/fly certs list -a swans-matrix --json
~/.fly/bin/fly ips list -a swans-matrix --json

# Cloudflare (Global API Key + email)
curl -s -H "X-Auth-Key: $CLOUDFLARE_API_KEY" \
  -H "X-Auth-Email: $CLOUDFLARE_EMAIL" \
  "https://api.cloudflare.com/client/v4/zones/08558bc596193952839448573229ab61/dns_records"
```

Notes discovered from the live API:

- `fly_app.org` mirrors the provider's read value `tao-hansen` (the API
  `organization.slug` for the personal org, which `flyctl orgs list` displays
  as `Tao Hansen` / slug `personal`). `fly_org_slug` stays `personal` for the
  provider and `fly_app_org` defaults to `tao-hansen` so `tofu plan` is clean.
- The Fly API reports `FLY_PROCESS_GROUP` and `PRIMARY_REGION` in the machine's
  live env, injected by `flyctl`; the provider models only the explicit
  `TUWUNEL_CONFIG=/data/tuwunel.toml` env entries.
- The live machine has `force_https=true` on port 80, `min_machines_running=1`,
  and a `service` health check with `grace_period=60s`. The `ampbase-io/fly`
  0.3.8 provider does not expose `force_https` or `min_machines_running` on the
  service, and does not expose `grace_period` or `name` on the nested `service`
  check block. The top-level machine `check` schema can define them, but our
  live check is in `service` (see below).

## Import procedure (already performed)

All eight original resources were imported into local state with `tofu import`
(state has since migrated to R2); no `tofu apply` was run. Import IDs used:

| Address | Import ID |
| --- | --- |
| `fly_app.tuwunel` | `swans-matrix` |
| `fly_volume.tuwunel_data` | `swans-matrix/vol_v390l2w0y7go07xv` |
| `fly_machine.tuwunel` | `swans-matrix/68397e1f017998` |
| `fly_cert.matrix` | `swans-matrix/matrix.swans.quest` |
| `fly_ip.shared_v4` | `swans-matrix/66.241.124.94` |
| `fly_ip.public_v6` | `swans-matrix/2a09:8280:1::26a:6e13:0` |
| `cloudflare_dns_record.matrix_a` | `08558bc596193952839448573229ab61/2bbcf084c32fd7c0f58f1d9601a8f7d1` |
| `cloudflare_dns_record.matrix_aaaa` | `08558bc596193952839448573229ab61/9bc77c9d980b9398b536422acf3be3fe` |

Example command shape:

```bash
cd terraform/fly-tuwunel
tofu import fly_app.tuwunel swans-matrix
tofu import fly_volume.tuwunel_data swans-matrix/vol_v390l2w0y7go07xv
tofu import fly_machine.tuwunel swans-matrix/68397e1f017998
tofu import fly_cert.matrix swans-matrix/matrix.swans.quest
tofu import fly_ip.shared_v4 swans-matrix/66.241.124.94
tofu import fly_ip.public_v6 swans-matrix/2a09:8280:1::26a:6e13:0
tofu import cloudflare_dns_record.matrix_a 08558bc596193952839448573229ab61/2bbcf084c32fd7c0f58f1d9601a8f7d1
tofu import cloudflare_dns_record.matrix_aaaa 08558bc596193952839448573229ab61/9bc77c9d980b9398b536422acf3be3fe
```

The five `fly_secret` resources cannot use `tofu import`: provider 0.3.8
does not implement `ImportState` for `fly_secret`, so `tofu import` fails with
`Resource Import Not Implemented`. The resources were seeded into local state
with `tofu state pull` and `tofu state push`. The seed used the provider's
`id` shape `swans-matrix/<SECRET_NAME>`, the live digest from
`GET /v1/apps/swans-matrix/secrets`, `value_wo = null`, the configured
`value_wo_version`, and `version = 0`. The token value is not in state; only
its `sha256` digest is in `value_wo_version`. The token state also marks
`value_wo_version` as sensitive to match the sensitive variable. The provider
has no documented import ID format because the resource has no `ImportState`
method.

### Import state alignment

This provider does not read back several configured fields on `Read`, so a
plain fresh import leaves them null and produces a spurious diff:

- `fly_volume`: `require_unique_zone` (default `true`, `RequiresReplace`) and
  `readopt_on_host_migration` (default `false`) are not returned by the API.
- `fly_machine`: `env`, `guest`, `mount`, `restart`, `service`, `stop_config`
  are write-only from the provider's perspective and remain null after import.
- `fly_ip.shared_v4`: `ImportState` infers `public_v4` from the IPv4 shape while
  the config says `shared_v4`; the resource uses `ignore_changes = [type]` to
  avoid a replace (the provider's `Read` never updates `type`).
- `fly_secret`: provider 0.3.8 has no `ImportState`. Local state was seeded with
  `tofu state pull` and `tofu state push`; `Read` refreshes only `digest` and
  never reads `value_wo` or `value_wo_version`. The token resource marks
  `sensitive_attributes` path `value_wo_version` to match the sensitive
  variable.

To obtain a clean plan without mutating Fly/Cloudflare, the imported local state
was aligned with `tofu state pull` / `tofu state push` (bump the state `serial`
by one; no API calls were made): volume flags were seeded to their schema
defaults (`require_unique_zone=true`, `readopt_on_host_migration=false`), and
the machine's write-only blocks were seeded from the planned values matching the
HCL. Backups from before each alignment were kept only in `/tmp` during the
import session; use the gopass state backup as the durable backup. If state is
lost, restore it with `just tuwunel-tofu-restore-state` rather than re-importing
and re-aligning by hand.

## Provider gaps and safety

`ampbase-io/fly` 0.3.8 cannot represent the full live machine spec:

- `service` has no `force_https` or `min_machines_running`; ports only model
  `port` and `handlers`. The nested `service` check block lacks `grace_period`
  and `name`; the top-level machine `check` schema can define them, but our
  live check is in `service`.
- The provider's machine update builder would drop any live fields it does not
  model if an apply ever ran with a machine change.
- The machine `Read` does not refresh the write-only config blocks, so drift in
  `env`, `guest`, `mount`, `service`, `restart`, or `stop_config` is invisible
  to `tofu plan`; verify with `fly machine status` / `fly machines show` before
  trusting a plan.
- `fly_app`, `fly_volume`, `fly_machine`, and all `fly_secret` resources have
  `prevent_destroy = true`. There is no `create_before_destroy`, which would be
  unsafe with a mounted volume.

Provider 0.3.8 also limits `fly_secret`:

- `fly_secret` has no `ImportState`, so `tofu import` fails with
  `Resource Import Not Implemented`.
- `fly_secret` create and update call `POST /v1/apps/{app}/secrets`. Fly stages
  the value as a new app secrets version. The call does not restart existing
  machines and does not update `fly_machine`.
- `fly_machine.min_secrets_version` is not set. Setting it would plan a
  `fly_machine` update, and provider 0.3.8 can drop live fields on machine
  updates.

Because of these gaps, treat this root as an inventory/plan root for the
supported fields. A full apply is intentionally not wrapped in a Justfile
recipe, because provider 0.3.8 can drop unmodeled live machine fields on apply.
The only apply recipe, `just tuwunel-tofu-apply-secrets`, passes explicit
`-target` flags for the five `fly_secret` resources and never updates
`fly_machine`. Review `tofu plan` and use the supported manual tooling.
Do not use `tofu apply` for changes involving `force_https`,
`min_machines_running`, health-check `grace_period`, or the tunnel config; make
those changes with the appropriate `flyctl`/Cloudflare tooling, then re-plan and
reconcile state. Never run `fly deploy` concurrently with OpenTofu.

## State backup and restore

State lives remotely in Cloudflare R2 (`home-manager-tfstate` /
`fly-tuwunel/terraform.tfstate`). Local `terraform.tfstate` files are gitignored
legacy copies and are not authoritative. Back up the remote state to gopass
after any state change:

```bash
just tuwunel-tofu-backup-state
```

The recipe reads remote state with `tofu state pull`, rotates the previous
gopass value into `dev/fly/tuwunel/terraform-state.backup`, and stores the new
state under `dev/fly/tuwunel/terraform-state` (it never prints state contents).
Restore with:

```bash
just tuwunel-tofu-restore-state
```

The restore recipe reads the state with raw `gopass show`, validates the state
JSON, initializes the R2 backend, and pushes the state back with
`tofu state push -force` (disaster recovery). Never run it concurrently with
other OpenTofu operations.

`terraform/oracle` uses the same pattern under
`dev/oci/oracle-cloud-nixos/terraform-state`.

## Automated `:latest` updates

Fly does not watch image tags: an existing Machine keeps the image digest it
was created or updated with. The scheduled workflow
`.github/workflows/tuwunel-update.yml` runs hourly at `:37` (and on
`workflow_dispatch`), compares the `linux/amd64` digest of
`ghcr.io/matrix-construct/tuwunel:latest` on GHCR with the Machine's
`image_ref.digest`, and runs `fly machine update <id> --image ...:latest --yes`
only when the digest changed. `scripts/tuwunel-auto-update.sh` then verifies
the new digest and that the Machine health checks pass. If the digest already
matches, the job exits without restarting anything.

The workflow runs on GitHub's runners so updates do not depend on the homelab.
It uses the GitHub environment `tuwunel-updater` (restricted to `main`) whose
`FLY_API_TOKEN` secret is an app-scoped Fly deploy token for `swans-matrix`,
also stored in gopass at `dev/fly/tuwunel/auto-update-token` (rotated after
its two-year expiry). To run the updater manually:

```bash
just tuwunel-auto-update
```

This updater only changes the live Machine image; it does not alter OpenTofu
state, and `fly_machine_image` remains `:latest` in the Terraform root.
