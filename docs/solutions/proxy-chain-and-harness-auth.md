# Local Proxy Chain & Agentic Harness Authentication

How LLM requests flow from a coding agent to the LEGO AI Model Gateway, and how
to connect a harness to the chain.

> **Every address, port, image, and mode named in this document is owned by
> `gateway.json`.** Do not copy a value out of here into a module — read it from
> `modules/gateway.nix` (Nix) or `gateway-ref` (Guile). See
> `docs/adr/0001-gateway-facts-cross-the-guix-seam-as-json.md` and `CONTEXT.md`.

## Explanation: what actually runs where

The chain is **not** the same on both machines, and that is deliberate.

### M-02877 (darwin) — headroom, with Caveman in front for pi

```
pi (lego-claude, modules/M-02877/token-toolchain.nix)
    │  base URL http://127.0.0.1:8787/compat/lego-claude
    ▼
┌──────────────────────────────────────────────────────────┐
│  Caveman proxy       (launchd, 127.0.0.1:8787)           │
│  • compat mount lego-claude, wire_dialect: anthropic     │
│  • keeps the bearer; forwards x-headroom-cwd             │
│  • CAVE_SSRF_ALLOWLIST=127.0.0.1 for the loopback hop    │
└──────────────────────────────────────────────────────────┘
    │  http://127.0.0.1:18787
    │
    │  Claude Code, omp and Caveman Code join here: base URL
    │  http://127.0.0.1:18787 (modules/agent-providers.nix)
    ▼
┌──────────────────────────────────────────────────────────┐
│  headroom            (host 18787 → container 8787)       │
│  • compresses context; caches originals for retrieval    │
│  • HEADROOM_MODE=cache — freezes prior turns so the      │
│    gateway's prefix cache keeps hitting. `token` would   │
│    compress harder but rewrites history, busting the     │
│    cache and costing more on a prefix-caching provider.  │
│  • passes auth through unchanged                         │
└──────────────────────────────────────────────────────────┘
    │  ANTHROPIC_TARGET_API_URL=https://api.genai.thelegogroup.com/claude
    ▼
  LEGO AI Model Gateway ──► upstream model vendor
```

We deleted local-model-proxy and Phoenix on 2026-10-14. local-model-proxy only
counted tokens and sent traces to Phoenix. The gateway request log records the
same data with billed costs (see Reference: observability).

**pi uses headroom, behind Caveman's proxy.** From 2026-10-14 to 2026-11-01,
den's `lego-claude` provider went straight to `/anthropic`, because headroom
0.40.0's `cache` mode wrote pi's whole conversation to the prompt cache again
at every new prompt (headroomlabs-ai/headroom#4213). 0.41.0 fixed that. pi now
sends `x-headroom-cwd`, because headroom does not find pi's working directory
itself (headroomlabs-ai/headroom#4442). `.decapod/managed/specs/OPERATIONS.md`,
"Token proxy chain (M-02877)" and "pi through the chain", has the
measurements.

### mahakala (Guix System + Guix Home) — no proxy since 2026-12-01

mahakala does not run headroom since 2026-12-01 (`home-manager-gr04`). pi, omp,
Caveman Code, Claude Code and agent-shell send requests straight to
`https://api.genai.thelegogroup.com/anthropic`. In 24 h, headroom saved 0.055%
of input tokens (43.5k of 78.9M). It cost about 1,470 CPU-s and 1.1 GB, and it
added p90 1.6 s and max 24 s of latency (headroomlabs-ai/headroom#5105). The
`headroom-data` volume stays, with its ledgers and models. The rest of this
section is the history of the headroom service.

headroom ran as a Guix Home OCI service under rootless podman
(`guix/home-configuration.scm`), published on `127.0.0.1:18787`. The 8787 host
port on mahakala belongs to caveman-proxy, so headroom cannot use it
(`home-manager-y23`). mahakala runs
no local-model-proxy and no Phoenix either. The gateway request log covers both
machines.
Its consumer is agent-shell inside Doom Emacs
(`modules/doom.d/modules/tools/agent-shell/config.el`), which points
`ANTHROPIC_BASE_URL` at `http://127.0.0.1:8787`.

Its state and its HuggingFace model cache live on the `headroom-data` volume,
with the same variables as M-02877: `HEADROOM_WORKSPACE_DIR`,
`HEADROOM_MEMORY_DB_PATH`, `HF_HOME` and `HF_HUB_DISABLE_XET`. It starts with
`podman run --pull newer`, so a start without network runs the local image.
On 2026-11-01 headroom had been down on mahakala for 45 hours. Shepherd had
started it at login before the network was up, every `--pull always` run had
exited 125, and shepherd had disabled the service. The config could not
reconfigure either: it still read the `storeUrl` and `savingsPath` keys, which
left `gateway.json` on 2026-10-23.

`HEADROOM_MODE` was absent from the Guix side until `home-manager-0pr.2`, so
mahakala silently ran headroom's built-in default mode. It is now set from
`gateway.json` on both substrates. The memory limit followed the same path: Guix
1.5.0's `oci-container-configuration` has no memory field and no default, so
mahakala ran headroom **uncapped** until `"memory": "4g"` was added to
`gateway.json` and passed through `extra-arguments`.

### Why the layers, and what you lose by skipping one

| layer | buys you | skippable? |
|---|---|---|
| headroom | context compression and prefix-cache stability | yes — point at the gateway directly, lose savings |
| gateway | model access, quota, billing | no |

## Reference: authentication

One secret for every consumer: **`LEGO_GATEWAY_API_KEY`**, a gateway virtual key
(`vk_…`), declared in `secretspec.toml` and stored per host by
`secretspec set`. It is stored through the `personal` alias: `secretspec.age` on M-02877 and the
keyring elsewhere. See the secretspec section of `README.md`. Per-harness keys were considered and rejected
(`home-manager-0pr.2`); see `CONTEXT.md`.

The key is never a value in this repo — always a **command** that prints it:

| consumer | how it resolves the key |
|---|---|
| pi | `apiKey` in `models.json` is `!secretspec get -f …/secretspec.toml LEGO_GATEWAY_API_KEY --reason '...'`; `!` is pi's marker for "run this and use the output". `--reason` is required by secretspec's `require_reason` audit policy |
| agent-shell | runs the same command at agent-process start, via advice on `agent-shell-anthropic-make-claude-client`; an empty or failing lookup raises a `user-error` naming the command instead of sending a blank header |
| Claude Code | `apiKeyHelper` in `~/.claude/settings.json` runs the same `secretspec get` command; Claude Code sends its output as both headers. It is set **per profile** by `harness-profile` (`~/.claude/profiles/{direct,gateway}.json`), not by hand: `apiKeyHelper` outranks OAuth, so `harness-profile use enterprise` removes it. `settings.json` holds no token |

Both `Authorization: Bearer <key>` and `x-api-key: <key>` reach the gateway
unchanged through the chain.

### Why `ANTHROPIC_*` is not set in launchd for Claude Code

`modules/M-02877/darwin.nix` deliberately sets no `ANTHROPIC_*` variables on the
`gascity-supervisor` agent. Claude Code's `~/.claude/settings.json` `env` block
overrides the inherited environment, so anything set in launchd is silently
ignored. Gateway URL and model IDs live there; the token does not — it comes
from `apiKeyHelper`.

A failing helper does not fail fast. With a bad or empty key the gateway returns
`401 {"detail":"Invalid authentication"}` and Claude Code retries up to 11 times
with backoff, so a broken `secretspec` looks like a hang of about two minutes, not
an error. Check `harness-profile status`, then run the helper command by hand.

### Other Claude Code secrets

Until 2026-09-23 `settings.json` `env` also inlined `CONFLUENCE_API_TOKEN`,
`CONTEXT7_API_KEY` and `GITHUB_PAT`, as well as a *second* gateway key distinct from
`LEGO_GATEWAY_API_KEY`. Every `harness-profile` backup and many agent transcripts
copied them. All four are treated as exposed. The `env` block cannot run commands,
so each consumer now resolves its token itself:

| secret | consumer | resolved by |
|---|---|---|
| `CONFLUENCE_API_TOKEN` | `mdc` (the `/confluence` command, `edit-confluence-page` skill) | zsh `initContent` in `modules/M-02877/dktaohan.nix` exports it from secretspec |
| `CONTEXT7_API_KEY` | `context7-mcp` in `~/.claude.json`; `ctx7` CLI | the MCP server's `/bin/sh -c` command runs `secretspec get` before `exec npx`; zsh also exports it for `ctx7` |
| `GITHUB_PAT` | none found (`gh` uses its own token) | declared in `secretspec.toml` only; `secretspec get GITHUB_PAT` on demand |

Zsh exports only reach processes started from a login shell. Anything launched
by launchd or a GUI app that needs Confluence must resolve the token itself.

## Reference: model IDs

Model IDs are **not** owned by `gateway.json` — they are routing, not
addressing. Nix-owned Claude IDs live in the `slots` attrset in
`modules/doom-emacs.nix`. OMP owns its model configuration, while its executable
is supplied declaratively by `llm-agents.nix` on both hosts.

The two declarative consumers previously disagreed: Pi used the current
`eu.anthropic.…-5` IDs while agent-shell still used stale Claude 4.6 IDs.
Declarative Pi management has since been removed. `config.el` carries
`@GATEWAY_{OPUS,SONNET,HAIKU}_MODEL@` placeholders that
`modules/doom-emacs.nix` substitutes from `slots` with `--replace-fail`, so a
renamed or dropped placeholder is a build error.

OMP model configuration and the hand-written `~/.cave/agent/models.json` are
outside this repository. Update them deliberately when gateway model generations
change; see `home-manager-l23` and `home-manager-8vh` for known Cave metadata
and key problems.

`anthropic-proxy` was Pi's provider name in `models.json` and nothing more.
Declarative Pi and its extensions are no longer managed by this repository.

## How-To: connect another harness

1. **Base URL** — `http://127.0.0.1:18787` (headroom) on M-02877, or
   `https://api.genai.thelegogroup.com/anthropic` to go direct. On mahakala,
   `http://127.0.0.1:8787`.
2. **Key** — resolve `LEGO_GATEWAY_API_KEY` through `secretspec get`, as a
   command, not a pasted value.
3. **Model IDs** — copy from the table above for the harness you are matching.

Example, Anthropic Python SDK through headroom on M-02877:

```python
import os, subprocess
from anthropic import Anthropic

key = subprocess.check_output(
    ["secretspec", "get", "-f",
     os.path.expanduser("~/.config/home-manager/secretspec.toml"),
     "LEGO_GATEWAY_API_KEY"], text=True).strip()

client = Anthropic(api_key=key, base_url="http://127.0.0.1:18787")
```

## How-To: verify a Guix-side change without mahakala

`just check` does not evaluate the Guix files at all
(`home-manager-0pr.4`), and darwin has no `guile` or `guix`. Run real Guix in a
container instead — this is how the `gateway.json` seam was validated:

```sh
container image pull registry.gitlab.com/debdistutils/guix/container:latest

# Render the actual OCI record out of home-configuration.scm and inspect it.
# Feed a shell script in on stdin; base64 the payloads so nothing has to survive
# two layers of quoting.  /root does not exist in the image, so create it.
{
  echo "set -e; export HOME=/root; mkdir -p /root/.config/home-manager"
  echo "echo '$(base64 < gateway.json | tr -d '\n')' | base64 -d > /root/.config/home-manager/gateway.json"
  echo "echo '$(base64 < probe.scm  | tr -d '\n')' | base64 -d > /root/probe.scm"
  echo "guix repl /root/probe.scm"
} > runner.sh

container run -i --rm registry.gitlab.com/debdistutils/guix/container:latest \
  /bin/sh < runner.sh
```

Build the probe by extracting the real helper definitions out of
`home-configuration.scm` with `sed` rather than retyping them, so the probe
exercises the same `gateway-ref` the reconfigure will.

A probe that imports `(gnu services containers)` and constructs the
`oci-container-configuration` can then inspect what Guix Home will hand podman.
Be careful which accessor you trust: `oci-container-configuration->options`
covers only *some* fields and returns `()` for a config whose payload is in
`extra-arguments`, so a green-looking empty result can mean "not rendered here",
not "nothing to render". Read `oci-container-run-invocation` in
`gnu/services/containers.scm` to see the full `run [OPTIONS] IMAGE [COMMAND]`
assembly order.

Two things this caught that review would not have:

- Guix's guile-json decodes JSON objects to **alists**, not hash tables, so
  `hash-ref` fails. `gateway-object-ref` accepts either.
- `(use-modules (json))` does resolve under Guix's own Guile, which is what made
  the whole approach viable.

Building a full `guix home` derivation additionally needs `guix-daemon` running
with build users — see the container project's README for that setup. It is not
required just to check field types and rendered options.

### What this verified for the `-m 4g` change

Running the probe against Guix **1.5.0** established three things that were
otherwise guesses:

- `oci-container-configuration->options` returns `()` for a config whose only
  interesting field is `extra-arguments` — so `->options` is *not* where the
  flag lands, and a probe that only prints it would wrongly look like a no-op.
  The value is carried on the record's `extra-arguments` field instead.
- In `oci-container-run-invocation`, `run-extra-arguments` is spliced **before**
  the image reference (`gnu/services/containers.scm`, the `run [OPTIONS] IMAGE
  [COMMAND]` form). So `-m 4g` reaches podman as a run option rather than being
  appended to headroom's own argv, which is the failure this check was for.
- `oci-sanitize-extra-arguments` accepts plain strings, so
  `(list "--pull" "always" "-m" (gateway-ref "headroom" "memory"))` passes the
  field's sanitizer.

Grepping the same module for `memory` returns only two lines, both about
delegating the `+memory` cgroup controller for rootless podman — confirming both
that Guix sets no limit of its own and that the controller is delegated, without
which rootless podman would silently ignore `-m`.

## Troubleshooting

| symptom | cause | fix |
|---|---|---|
| `401 Not authenticated` | missing or empty auth header | run the `secretspec get` command by hand; confirm it prints a `vk_…` value |
| `secretspec` error `Accessing secrets requires a reason` | `require_reason` policy added to `secretspec.toml`/keyring after every `secretspec get`/`run` call in this repo was written | every embedded call needs `--reason "<why>"`; see `modules/gateway.nix` `keyCommand`, `modules/M-02877/{darwin,dktaohan}.nix` token lookups, and `Justfile`'s `cachix-push` |
| `400 Malformed Authorization header` | the auth value is a literal variable name rather than a resolved key, **or** the request hit a colliding port | ensure the key comes from a `!command` / `call-process`; confirm the base URL is the Apple-container host port, not another runtime |
| `406 Not found any available model` | model ID not in the gateway's list | use an ID from the model table above |
| connection refused on `:18788` | a pi session that started before 2026-10-14 18:19Z still uses the deleted local-model-proxy | restart the pi session |
| connection refused on `:18787` | headroom is not running | `container ls`; restart the `com.headroom.proxy` launchd agent |
| intermittent `400` from a working config | **host-port collision** — another runtime bound the same port, and `localhost` resolves IPv6-first | the chain is pinned to distinct host ports and consumers use `127.0.0.1`; verify with `lsof -nP -iTCP:18787 -sTCP:LISTEN` |
| requests hang for minutes | headroom's upstream connection pool wedged (seen after ~2 days uptime, sockets in `CLOSE_WAIT`); `/livez` still returns 200 | compare `/livez` (fast) against `/readyz` (hangs). **Do not use `container stop`** — see the row below. Kill the `container-runtime-linux` helper and let launchd `KeepAlive` relaunch it. `HEADROOM_HTTP2=off` is the permanent fix for the GOAWAY variant |
| **every** endpoint times out — `/livez` too — but `container list` still says `running` and `KeepAlive` never fires | the gateway speaks HTTP/2 and its LB recycled the shared connection with a GOAWAY (`ConnectionTerminated error_code:0` in `/tmp/headroom.err`). `error_code:0` is `NO_ERROR`, a routine recycle. Uvicorn runs a **single worker**, so stalled upstream calls saturate the only event loop | fixed by `"http2": "off"` in `gateway.json`, wired on both substrates. Confirm the trigger with `grep ConnectionTerminated /tmp/headroom.err` and `curl -s -o /dev/null -w '%{http_version}'` against the gateway (returns `2`) |
| headroom dies and restarts on its own; launchd records **exit code 137**; the log stops mid-request with no traceback | kernel OOM kill. headroom measures ~950 MB resident with `--memory --learn`, and Apple `container` caps containers at **1024 MB by default** — measured 967 MB against 1024 MB, 94.5% and climbing, with `SwapTotal 0`. `SIGKILL` gives Python no chance to log, so it looks like a wedge rather than a crash. Unlike the row above, `grep ConnectionTerminated` finds nothing | fixed by `"memory": "4g"` in `gateway.json`. Verify with `container exec headroom sh -c 'cat /sys/fs/cgroup/memory.current /sys/fs/cgroup/memory.max'`; sustained >90% is the cause. `memory.events` has an `oom_kill` counter but it **resets when the container is recreated**, so a fresh `0` does not rule this out |
| `container stop <name>` hangs forever, and so does `container stop -s KILL` | Apple `container` 1.2.0 fails to deliver the signal over XPC — `/tmp/headroom.err` shows `failed to send signal: ["signal": 15, "error": invalidArgument: "missing signal in xpc message"]`. It also deadlocks the launchd agent, whose own prestart `container stop` never returns. The `container run --rm` supervisor can die (exit 137) without cleaning up, orphaning the `container-runtime-linux` helper while `container list` still reports `running` | `kill -9` the orphaned helper directly (`ps ax` and match on `container-runtime-linux`); `KeepAlive` then recreates the container. Always run `container stop` in the background so a hang can't block the shell |
| mahakala costs look different from M-02877 | before `home-manager-0pr.2`, `HEADROOM_MODE` was unset there | fixed; takes effect on the next `guix home reconfigure` |
| 200 but slow on the first request of a session | headroom compression overhead | normal |

`/livez` is pure process liveness. `/readyz` and `/health` also probe upstream
and will hang when the pool wedges, which is why startup gating uses `/livez`.

Nothing in either runtime restarts a wedged-but-alive headroom: launchd
`KeepAlive` and Docker restart policies only fire on process **death**, and a
Compose healthcheck only marks a container unhealthy. The `headroom-watchdog`
launchd agent in `modules/M-02877/darwin.nix` closes that gap — it probes
`/readyz` every 60s, acts on the third consecutive failure, kills the helper,
and then holds a 10-minute cooldown so a container crash-looping for an
unrelated reason isn't restarted every minute. It has fired in anger once and
recovered the chain in ~2.5 minutes.

> A watchdog that searches `ps` for its own container **matches itself**: a
> launchd agent's `/bin/sh -c <script>` process carries the whole script text in
> its command line. Anchor on the executable path field (`$2 ~ /…$/`), not a
> substring search over the whole line. Note also that Nix indented strings
> treat `\/` as an ill-defined escape and **strip the backslash**, which silently
> corrupts an awk regex — avoid backslashes in embedded awk entirely.

## Reference: observability

- **Gateway request log** — `https://app.genai.thelegogroup.com` `/logs` and
  `/usage`, with an Entra token from `az account get-access-token --scope
  api://917243ee-d114-44a7-bb10-09ae72bf100d/.default`. Billed usage and cost
  per request, session and day, with cache reads and writes. The LEGO
  `genai-menu-app` shows the same data in the menu bar.
- **pi** — `/session`, and the usage of each request in the session file
- **headroom stats** — <http://localhost:18787/stats>, compression savings
- **RTK** — `rtk gain`, CLI output compression, unrelated to the chain

## Related beads

- `home-manager-0pr.2` — gave the gateway one owner (this document's premise)
- `home-manager-0pr.3` — one tier-routing module; owns the model-ID catalogue
- `home-manager-l23` — `~/.cave/agent` is unmanaged and holds a literal key
- `home-manager-8vh` — catalogue metadata disagrees between the two copies
- `home-manager-0pr.4` — `just check` does not cover Guix, images, or tofu
- `home-manager-zdo` — `/v1/*` is unauthenticated on a non-loopback bind;
  `HEADROOM_PROXY_TOKEN` unset. M-02877 publishes headroom on all interfaces,
  which is a one-value change in `gateway.json`
