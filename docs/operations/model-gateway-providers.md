# Reaching LEGO's AI Model Gateway from pi

Short version: three pi providers, all on the same gateway credential.

| provider | goes through | models |
|---|---|---|
| `lego-claude` | headroom cache proxy, `127.0.0.1:18787` | Opus 5.5, Sonnet 5.5, Haiku 4.5 |
| `lego-claude-direct` | gateway directly (`/anthropic`) | same |
| `lego-openai` | gateway directly (`/openai/v1`) | GPT-5.6 Sol, Terra, Luna |

`lego-claude` is the default route; headroom is what makes a prefix cache hit
across harnesses. `-direct` is the escape route when headroom is down.
`lego-openai` is direct because headroom has no OpenAI upstream configured
(`home-manager-36r`).

## Use it

```bash
pi --list-models lego-                    # see what loaded
pi --model lego-openai/gpt-5.6-luna-2026-07-09
pi -p --model lego-claude/eu.anthropic.claude-opus-5-5 "summarise this repo"
```

Inside pi, `/model` picks and `Ctrl+S` makes it the default for new sessions.

## Credential

One credential, `LEGO_GATEWAY_API_KEY`, lives in `secretspec.toml`. Both
providers' `apiKey` fields are a `!command` that runs
`secretspec get -f ~/.config/home-manager/secretspec.toml LEGO_GATEWAY_API_KEY`
at agent start, caches it at `~/.local/state/gateway-key.cache`, and logs
misses to `~/.local/state/secretspec-gateway.log`. There are no gateway
environment variables to export and no key in the Nix store or the models file.

## Where the facts live

- `gateway.json` — base URL, path suffixes, model ids, ceilings, cache rates,
  headroom image/port. Single owner for both substrates.
- `modules/gateway.nix` — Nix reader; derives `anthropicUrl`, `openaiUrl`,
  loopback URLs.
- `modules/agent-providers.nix` — writes the two Claude providers into
  `~/.pi/agent/models.json` on activation and owns `lego-claude-direct`.
- `guix/home-configuration.scm` — Guix reader; headroom container env and port.
- `~/.pi/agent/models.json` — the OpenAI provider is *hand-owned* here on
  purpose (models and auth are not in the store). Activation only adds the
  Claude providers and leaves `lego-openai` alone while
  `agentProviders.pi.openai` is null.

## The asymmetry to remember

Pi appends `/v1/messages` itself, so the Anthropic base URL stops at
`/anthropic`. The OpenAI provider keeps its `/v1`. Claude ids need the `eu.`
prefix. Both are already spelled correctly in the files above; this is only a
warning against "fixing" them.

## Change a model

- Claude: edit `models` in `gateway.json`, then
  `just deploy-mahakala-hm` on this machine (and redeploy the Darwin host).
- OpenAI: edit the model entry in `~/.pi/agent/models.json`; no deploy.

Verify either with `pi --list-models lego-` and one real call:

```bash
pi -p --model lego-openai/gpt-5.6-luna-2026-07-09 "Reply with exactly: ok"
```

## Known gaps

- GPT-5.6 has no cost metadata yet, so pi reports those sessions at $0. Rates
  are at `https://app.genai.thelegogroup.com/models` (Entra token needed).
- `lego-openai` gets no headroom prefix caching until `OPENAI_TARGET_API_URL`
  is set for the container — tracked as `home-manager-36r`.
- The gateway does not serve `GET /v1/models` (404). Model ids were verified by
  a real request on 2026-11-28, not by listing.
