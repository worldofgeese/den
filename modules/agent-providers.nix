#
# Provider wiring for the CLI coding agents.
#
# modules/shared-devtools.nix installs omp, pi, claude-code and Caveman Code;
# until now each was expected to find the model gateway on its own, and only
# the one Emacs spawns (modules/doom.d/.../agent-shell/config.el) actually did.
# The rest either sat on a vendor default or, in Caveman Code's case, carried a
# hand-pasted `vk_...` key in an untracked file (home-manager-l23).
#
# Shapes come from the gateway's own setup docs, which are the authoritative
# statement of what it requires and are not published as prose anywhere in this
# repo's reach: LEGO/ai-model-gateway-client, src/features/docs/pages/{PiPage,
# ClaudeCodePage,OpencodePage}.tsx. Addresses, ids and the key command come
# from gateway.json via modules/gateway.nix, so this file holds adapters only.
#
# Those docs hand you a credential to paste or export, which suits a human
# setting up one laptop. This is a store-rendered config, so the one place this
# file departs from them is the credential: it is never a value here. Every
# harness takes a *command* that prints it at agent-process start, so it reaches
# neither the Nix store nor the work tree (ADR 0001). omp, pi and Caveman Code
# read a `!command` apiKey themselves; Claude Code has no such marker, so its
# wrapper runs the lookup and exports the result.
#
# Refs: home-manager-l23, home-manager-8vh, home-manager-0pr.2
{
  den,
  gateway,
  inputs,
  ...
}: {
  den.aspects.agentProviders.homeManager = {
    config,
    lib,
    pkgs,
    ...
  }: let
    agents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};

    # On M-02877 the harnesses use headroom's loopback port. headroom rewrites
    # prior turns and forwards upstream, so a prefix cache hits across them.
    #
    # mahakala goes straight to the gateway's /anthropic endpoint, the same
    # URL as pi's lego-claude-direct provider. In 24 h on mahakala, headroom
    # saved 0.055% of input tokens (43.5k of 78.9M). It cost about 1,470
    # CPU-s and 1.1 GB, and it added p90 1.6 s and max 24 s of latency
    # (headroomlabs-ai/headroom#5105). The owner stopped it on 2026-12-01
    # (home-manager-gr04). agent-shell uses the same address.
    baseUrl =
      if pkgs.stdenv.hostPlatform.isDarwin
      then gateway.headroom.loopbackUrl "M-02877"
      else gateway.anthropicUrl;

    keyCommand = gateway.keyCommand config.home.homeDirectory;

    inherit (gateway) models modelIds;

    # The gateway rejects the per-tool `eager_input_streaming` field that these
    # harnesses send by default, surfacing as "Extra inputs are not permitted".
    # The vendor docs require this on every Claude provider. Not reproducible
    # against the live gateway on 2026-09-19 (all three endpoints accepted the
    # field), so this is carried on the documented requirement rather than on a
    # failure seen here -- it costs nothing if the gateway has since relaxed.
    compat.supportsEagerToolInputStreaming = false;

    # One provider block, spelled the way each fork's schema wants it.
    #
    # pi and Caveman Code share a models.json schema. omp renamed the file to
    # models.yml and validates it strictly: an unknown key disables *all*
    # custom providers with a warning, so pi's `forceAdaptiveThinking` and
    # `thinkingLevelMap` must not appear there. omp's equivalent is a
    # `thinking.mode` of "anthropic-adaptive" (verified against its embedded
    # ModelThinkingSchema / ApiCompatSchema).
    #
    # pi gets `cost` from gateway.json and the prompt-cache lifetime. pi keeps a
    # prompt cache warm during a long tool run only for a model that has both,
    # and it shows session cost only when `cost` is set.
    piModel = slot: let
      model = models.${slot};
    in
      model
      // {
        inherit compat;
        inherit (gateway) promptCache;
      }
      // lib.optionalAttrs model.reasoning {
        thinkingLevelMap = {
          xhigh = "xhigh";
          max = "max";
        };
        compat = compat // {forceAdaptiveThinking = true;};
      };

    # omp gets no `cost`: its strict schema is not verified for that key, and
    # one unknown key disables every custom provider.
    ompModel = slot: let
      model = builtins.removeAttrs models.${slot} ["cost"];
    in
      model
      // {inherit compat;}
      // lib.optionalAttrs model.reasoning {
        thinking = {
          mode = "anthropic-adaptive";
          efforts = ["minimal" "low" "medium" "high" "xhigh" "max"];
        };
      };

    mkProvider = mkModel: {
      inherit baseUrl;
      api = "anthropic-messages";
      # Resolved per request, not at activation.
      apiKey = "!${keyCommand}";
      # The gateway authenticates with a bearer token, not an x-api-key.
      authHeader = true;
      models = map mkModel ["opus" "sonnet" "haiku"];
    };

    # pi's provider can take a host-specific first hop (agentProviders.pi).
    piProvider =
      mkProvider piModel
      // {inherit (config.agentProviders.pi) baseUrl;}
      // lib.optionalAttrs (config.agentProviders.pi.headers != {}) {
        inherit (config.agentProviders.pi) headers;
      };
    piProviderJson = pkgs.writeText "pi-lego-claude.json" (builtins.toJSON piProvider);
    # The same models, straight to the gateway's /anthropic endpoint (pi's
    # documented one), with no proxy in between. Swapping is a pi model pick:
    # `/model lego-claude-direct/<id>` or back to `lego-claude/<id>`, and
    # Ctrl+S in the picker saves the pick for new sessions. The empty
    # x-api-key keeps the key out of that header; the gateway reads only the
    # bearer.
    piDirectProvider =
      mkProvider piModel
      // {
        baseUrl = gateway.anthropicUrl;
        headers."x-api-key" = "";
      };
    piDirectProviderJson = pkgs.writeText "pi-lego-claude-direct.json" (builtins.toJSON piDirectProvider);
    # Route an existing OpenAI provider without putting its key or models in the store.
    piOpenaiRouteJson = pkgs.writeText "pi-lego-openai-route.json" (builtins.toJSON (
      if config.agentProviders.pi.openai == null
      then null
      else config.agentProviders.pi.openai // {directBaseUrl = "${gateway.openaiUrl}/v1";}
    ));
    piModels = mkProvider piModel;
    ompModels = mkProvider ompModel;

    # These files are the harness's own scratchpad as much as ours: /model
    # writes a picked default back. A store symlink would make that write fail.
    # So HM writes only providers.lego-claude and keeps every other key.
    # Until 2026-12-01 HM seeded the file only when it was absent. The omp and
    # Caveman Code files on mahakala then kept a dead 127.0.0.1:8787 address.
    # M-02877 still only seeds an absent file, so its local edits stay.
    seedOnly = pkgs.stdenv.hostPlatform.isDarwin;
    mergeProvider = name: path: provider: let
      source = pkgs.writeText name (builtins.toJSON provider);
      file = lib.escapeShellArg path;
    in
      lib.hm.dag.entryAfter ["writeBoundary"] ''
        if [ -e ${file} ] && ${lib.boolToString seedOnly}; then
          :
        elif merged="$( (cat ${file} 2>/dev/null || echo '{}') | ${lib.getExe pkgs.jq} --slurpfile p ${source} \
            '.providers = ((.providers // {}) + {"lego-claude": $p[0]})')"; then
          if [ ! -e ${file} ] || [ "$merged" != "$(${lib.getExe pkgs.jq} . ${file})" ]; then
            run mkdir -p ${lib.escapeShellArg (builtins.dirOf path)}
            if [ -z "''${DRY_RUN:-}" ]; then
              (umask 077 && printf '%s\n' "$merged" >${file}.hm-tmp) && mv ${file}.hm-tmp ${file}
            else
              echo "would write ${path}"
            fi
          fi
        else
          warnEcho "could not merge the lego-claude provider into ${path}; left it unchanged"
        fi
      '';

    # Not `export X="$(cmd)"`: that would swallow a failing lookup and hand
    # Claude Code an empty token, which surfaces as a confusing auth error
    # rather than the real one. Left unset on failure so the CLI says so.
    tokenLookup = ''
      if [ -z "''${ANTHROPIC_AUTH_TOKEN:-}" ]; then
        if _token="$(${keyCommand})"; then
          export ANTHROPIC_AUTH_TOKEN="$_token"
        fi
        unset _token
      fi
    '';

    home = config.home.homeDirectory;
  in {
    options.agentProviders.pi = {
      baseUrl = lib.mkOption {
        type = lib.types.str;
        default = baseUrl;
        description = ''
          Upstream for pi's `lego-claude` provider. Defaults to Headroom on
          M-02877 and to the gateway's /anthropic endpoint on mahakala.
          The Caveman extension can select a verified proxy route to it.
        '';
      };
      headers = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        description = "Extra request headers for pi's `lego-claude` provider.";
      };
      openai = lib.mkOption {
        type = lib.types.nullOr (lib.types.submodule {
          options = {
            baseUrl = lib.mkOption {type = lib.types.str;};
            headers = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = {};
            };
          };
        });
        default = null;
        description = "Route for an existing lego-openai provider, with a lego-openai-direct escape route. Its models and authentication stay unchanged.";
      };
    };

    config.home.activation = {
      ompGatewayProvider = mergeProvider "omp-lego-claude.json" "${home}/.omp/agent/models.json" ompModels;
      # Den owns the two Claude providers and the optional OpenAI routes.
      # Keep the existing OpenAI models, authentication and extra headers.
      # lego-openai-direct stays usable if a local proxy is unavailable.
      piGatewayProvider = lib.hm.dag.entryAfter ["writeBoundary"] ''
        models=${lib.escapeShellArg "${home}/.pi/agent/models.json"}
        current='{}'
        [ -e "$models" ] && current="$(cat "$models")"
        if merged="$(printf '%s' "$current" | ${lib.getExe pkgs.jq} --slurpfile p ${piProviderJson} --slurpfile d ${piDirectProviderJson} \
            --slurpfile r ${piOpenaiRouteJson} -f ${./agent-providers/pi-providers.jq})"; then
          if [ ! -e "$models" ] || [ "$merged" != "$(${lib.getExe pkgs.jq} . "$models")" ]; then
            run mkdir -p ${lib.escapeShellArg "${home}/.pi/agent"}
            if [ -z "''${DRY_RUN:-}" ]; then
              (umask 077 && printf '%s\n' "$merged" >"$models.hm-tmp") && mv "$models.hm-tmp" "$models"
            else
              echo "would write $models"
            fi
          fi
        else
          warnEcho "pi: could not merge managed providers into $models; left it unchanged"
        fi
      '';
      caveGatewayProvider = mergeProvider "cave-lego-claude.json" "${home}/.cave/agent/models.json" piModels;
    };

    # Claude Code takes the plain ANTHROPIC_* environment the vendor docs
    # prescribe -- the same variables, resolved the same way, as the agent-shell
    # that Emacs spawns (modules/doom.d/modules/tools/agent-shell/config.el:85).
    # Reusing that shape keeps one mechanism for this harness, not two.
    #
    # The docs pass the token as a value, which cannot be declared here: both
    # home.sessionVariables and a shell profile render into the world-readable
    # store, and ADR 0001 keeps the key out of it. So the lookup runs at process
    # start instead, the same trick the Darwin config uses for CHORUS_API_KEY
    # (modules/M-02877/dktaohan.nix:392). The value exists only in the
    # environment of the process about to spend it.
    #
    # A wrapper rather than shell init, because Home Manager does not own the
    # shell on mahakala: Guix Home does, and its bashrc returns early for
    # non-interactive shells (guix/bashrc:5-8), so an export there would miss
    # every agent spawned by Emacs, a timer, or another tool. The wrapper also
    # leaves ~/.claude/settings.json wholly to the user -- no settings layer, so
    # hooks, permissions and plugins keep working untouched.
    #
    # This replaces agents.claude-code in modules/shared-devtools.nix rather
    # than joining it: two derivations shipping bin/claude collide in one
    # profile. symlinkJoin keeps the rest of the package and swaps the
    # entrypoint. --set-default keeps every variable overridable from the
    # calling environment, so a one-off run against another model, or straight
    # at the gateway instead of through headroom, needs no edit here.
    config.home.packages = [
      (pkgs.symlinkJoin {
        name = "claude-code-gateway";
        paths = [agents.claude-code];
        nativeBuildInputs = [pkgs.makeWrapper];
        postBuild = ''
          rm "$out/bin/claude"
          makeWrapper ${lib.getExe' agents.claude-code "claude"} "$out/bin/claude" \
            --run ${lib.escapeShellArg tokenLookup} \
            --set-default ANTHROPIC_BASE_URL ${lib.escapeShellArg baseUrl} \
            --set-default ANTHROPIC_DEFAULT_OPUS_MODEL ${lib.escapeShellArg modelIds.opus} \
            --set-default ANTHROPIC_DEFAULT_SONNET_MODEL ${lib.escapeShellArg modelIds.sonnet} \
            --set-default ANTHROPIC_DEFAULT_HAIKU_MODEL ${lib.escapeShellArg modelIds.haiku} \
            --set-default ANTHROPIC_MODEL ${lib.escapeShellArg modelIds.opus} \
            --set-default ANTHROPIC_SMALL_FAST_MODEL ${lib.escapeShellArg modelIds.haiku}
        '';
      })
    ];
  };
}
