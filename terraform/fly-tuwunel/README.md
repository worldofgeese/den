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

It deliberately does **not** manage the Cloudflare Tunnel ingress config for
loving-kypris. That config has 14 ingress rules and the obsolete Matrix rule
has already been removed.

State is local and gitignored (`terraform.tfstate`), following the
`terraform/oracle` convention. `terraform.tfvars` is also gitignored; only
`terraform.tfvars.example` is committed.

## Credentials

Never put credentials in `terraform.tfvars`, and never print them.

```bash
export FLY_API_TOKEN="$(~/.fly/bin/fly auth token)"
export CLOUDFLARE_API_KEY="$(gopass show -o tokens/cloudflare/api-key)"
export CLOUDFLARE_EMAIL="cloudflare@tao.mozmail.com"
```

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
just tuwunel-tofu-output matrix_url
just tuwunel-tofu-backup-state
just tuwunel-tofu-restore-state
```

Direct OpenTofu equivalents (the recipes use `nix run nixpkgs#opentofu`):

```bash
cd terraform/fly-tuwunel
tofu init
tofu fmt -recursive
tofu fmt -check -recursive
tofu validate
tofu plan
```

`tofu plan` must be clean (no create/update/destroy) for the current state of
this root. There is no `just tuwunel-tofu-apply` recipe because provider 0.3.8
can drop unmodeled live machine fields on apply. Review `tofu plan` and use the
supported manual tooling described in **Provider gaps and safety** below. Never run `fly deploy` (or other mutating `flyctl` commands) concurrently
with OpenTofu; they mutate the same app/machine/volume behind Terraform's back.
If `flyctl` is used for a change, stop, let it finish, then re-run `tofu plan`
and reconcile state/config before any further OpenTofu work.

## Registration and users

Token-gated registration is enabled on the live service. The registration flow
returns `{"flows":[{"stages":["m.login.registration_token"]}]}`. Users register
at `https://matrix.swans.quest` with the token, for example from a Matrix
client that supports `m.login.registration_token`, or through the Matrix
client-server API.

These Fly app secrets on `swans-matrix` enable it:

- `TUWUNEL_REGISTRATION__ENABLE=true`
- `TUWUNEL_REGISTRATION__GRANT_ADMIN_TO_FIRST_USER=false`
- `TUWUNEL_REGISTRATION__TOKEN=<secret>`

The token value is stored in gopass at
`services/matrix/swans-quest/registration-token`. Never print it.
`TUWUNEL_REGISTRATION__GRANT_ADMIN_TO_FIRST_USER=false` is critical. Without
it, Tuwunel grants server admin to the first ordinary registrant while the
admin room has one member.

Share the token only with people granted access. To rotate the token, generate
a new value, store it in gopass, and update the Fly secret from stdin:

```bash
gopass show -o services/matrix/swans-quest/registration-token \
  | ~/.fly/bin/fly secrets set TUWUNEL_REGISTRATION__TOKEN=- --stage
~/.fly/bin/fly secrets deploy -a swans-matrix
```

Never echo the token. The provider ignores secret env drift and does not manage
Fly app secrets. Keep this out-of-band `flyctl` workflow, and do not run it
concurrently with OpenTofu.

Enablement does not change the existing `@basilisk:matrix.swans.quest` service
account or the rooms for the swans.quest game. Federation with
`@tao:beeper.com` is also unchanged.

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

All eight resources were imported into local state with `tofu import`; no
`tofu apply` was run. Import IDs used:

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
- `fly_app`, `fly_volume`, and `fly_machine` all have `prevent_destroy = true`.
  There is no `create_before_destroy`, which would be unsafe with a mounted
  volume.

Because of these gaps, treat this root as an inventory/plan root for the
supported fields. Apply is intentionally not wrapped in a Justfile recipe,
because provider 0.3.8 can drop unmodeled live machine fields on apply. Review
`tofu plan` and use the supported manual tooling.
Do not use `tofu apply` for changes involving `force_https`,
`min_machines_running`, health-check `grace_period`, or the tunnel config; make
those changes with the appropriate `flyctl`/Cloudflare tooling, then re-plan and
reconcile state. Never run `fly deploy` concurrently with OpenTofu.

## State backup and restore

State lives locally at `terraform/fly-tuwunel/terraform.tfstate` and is
gitignored. Back it up to gopass after any state change:

```bash
just tuwunel-tofu-backup-state
```

The recipe stores `terraform/fly-tuwunel/terraform.tfstate` under
`dev/fly/tuwunel/terraform-state` and the `.backup` file under
`dev/fly/tuwunel/terraform-state.backup` (it never prints state contents).
Restore with:

```bash
just tuwunel-tofu-restore-state
```

The restore recipe reads the state with raw `gopass show`, without `-o`, into
a temporary file. It validates the state JSON before it touches local targets,
then moves the file into place atomically. If the backup gopass entry is absent
or invalid, the recipe leaves the existing `.backup` file unchanged.

`terraform/oracle` uses the same pattern under
`dev/oci/oracle-cloud-nixos/terraform-state`.
