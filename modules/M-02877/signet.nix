{...}: {
  # Personal Signet on M-02877: the compiled macOS binary under launchd.
  #
  # Until #233 this ran the ghcr.io image in a distrobox inside the podman VM.
  # #233 turned that off because the VM (8 vCPU) and Signet 1.0.1's idle loop
  # drained the battery. The native binary needs no VM, and from 1.0.2-next
  # local auth mode binds only loopback anyway, which a published podman port
  # cannot reach (guix/home-configuration.scm has the same note for mahakala).
  # Podman stays disabled (disableBatteryDrainAgents in agent-integrations.nix).
  #
  # The pinned build is upstream v1.0.2-next.2670 (which fixed the 1.0.1
  # idle-CPU loop, Signet-AI/signetai#2311) plus one fix, released on the
  # worldofgeese/signetai fork as v1.0.2-next.2670-den.1. Upstream 2670 still
  # used ~70% of a core here: this database has memories of two agents
  # (default, tao.hansen), and the embedding tracker re-embedded the same
  # batch every 15 s after `evidence_missing`. The fix is upstream PR
  # Signet-AI/signetai#2605; go back to an upstream release once it ships.
  # Move the version, URL and hash together; the start script snapshots the
  # database whenever the version changes, the same rule as
  # guix/container-updater.sh on mahakala.
  den.aspects.dktaohan.homeManager = {
    pkgs,
    lib,
    config,
    ...
  }: let
    home = config.home.homeDirectory;
    agentsDir = "${home}/.agents";
    version = "1.0.2-next.2670-den.1";
    # Built outside upstream CI, so the hash is the only provenance: the
    # asset is `bun run build:native-bun` (bun 1.4.2, the repo's
    # packageManager) of fork commit c4d3830d7 on branch
    # den/v1.0.2-next.2670-tracker-fix, after
    # `bun scripts/version-sync.ts --to 1.0.2-next.2670`. It is ad-hoc signed,
    # not Developer ID signed. SECURITY.md (Supply Chain Security) has the rest.
    signet = pkgs.runCommand "signet-${version}" {} ''
      install -Dm755 ${pkgs.fetchurl {
        url = "https://github.com/worldofgeese/signetai/releases/download/v${version}/signet-darwin-arm64";
        hash = "sha256-ho1TCz0R9rLz0uANBAuLuy/O7VZ/p0oj4LolzfIuciw=";
      }} $out/bin/signet
    '';

    # The daemon's own start step. Each run:
    # - snapshots signet.db with sqlite's online backup when the pinned version
    #   differs from the last one that started, so a schema migration in a new
    #   release can be undone. The version marker is written right after the
    #   snapshot, so a later failure cannot cause a new copy on every launchd
    #   restart. Only the newest three snapshots are kept, the same rule as
    #   guix/container-updater.sh on mahakala;
    # - turns off Signet's self-update. agent.yaml ships `auto_install: true`
    #   on the nightly channel, which would replace the pin with whatever
    #   nightly is current; den moves the version instead. yq edits the key in
    #   place (Signet reads `auto_install` or `autoInstall`). The check after
    #   it logs a warning instead of stopping the daemon. On a fresh install
    #   agent.yaml does not exist yet; the next start turns the update off.
    # - gives the daemon the PATH an interactive shell has, as for
    #   chorus-pi-daemon, because launchd starts it with /usr/bin:/bin only.
    signetDaemon = pkgs.writeShellApplication {
      name = "signet-daemon";
      runtimeInputs = [pkgs.sqlite pkgs.yq-go pkgs.coreutils pkgs.findutils];
      text = ''
        agents=${lib.escapeShellArg agentsDir}
        snapshots=${lib.escapeShellArg "${home}/.agents-snapshots"}
        marker="$agents/.den-signet-version"
        if [ -f "$agents/data/signet.db" ] && [ "$(cat "$marker" 2>/dev/null)" != ${lib.escapeShellArg version} ]; then
          snap="$snapshots/$(date +%Y%m%dT%H%M%S)-before-${version}"
          mkdir -p "$snap"
          sqlite3 "$agents/data/signet.db" ".backup '$snap/signet.db'"
          echo "signet-daemon: snapshot of signet.db in $snap" >&2
          find "$snapshots" -mindepth 1 -maxdepth 1 -type d -name '*-before-*' \
            | sort -r | tail -n +4 | xargs -r rm -rf --
        fi
        printf '%s\n' ${lib.escapeShellArg version} > "$marker"

        yaml="$agents/agent.yaml"
        if [ -f "$yaml" ]; then
          if [ "$(yq '.updates.auto_install // .updates.autoInstall' "$yaml" 2>/dev/null)" != false ]; then
            yq -i '.updates.auto_install = false | del(.updates.autoInstall)' "$yaml" \
              || echo "signet-daemon: could not edit $yaml" >&2
          fi
          if [ "$(yq '.updates.auto_install' "$yaml" 2>/dev/null)" != false ]; then
            echo "signet-daemon: WARNING: Signet self-update is not off in $yaml" >&2
          fi
        else
          echo "signet-daemon: no $yaml yet; self-update is turned off at the next start" >&2
        fi

        export PATH="/etc/profiles/per-user/${config.home.username}/bin:${home}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        export SIGNET_DAEMON_ENTRYPOINT=1 SIGNET_PATH="$agents" SIGNET_PORT=3850
        exec ${signet}/bin/signet
      '';
    };
  in {
    # The CLI. The old distrobox export in ~/.local/bin shadows it on PATH and
    # needs the podman VM, so activation removes that one file if it is still
    # the distrobox wrapper.
    home.packages = [signet];
    home.activation.removeDistroboxSignet = lib.hm.dag.entryAfter ["writeBoundary"] ''
      wrapper=${lib.escapeShellArg "${home}/.local/bin/signet"}
      if [ -f "$wrapper" ] && grep -q '^# distrobox_binary' "$wrapper"; then
        run rm -f "$wrapper"
      fi
    '';

    # Background ProcessType lets macOS throttle CPU and I/O. KeepAlive with a
    # ThrottleInterval restarts a crashed daemon without a hot loop.
    launchd.agents.signet = {
      enable = true;
      config = {
        Label = "com.dktaohan.signet";
        ProgramArguments = ["${signetDaemon}/bin/signet-daemon"];
        EnvironmentVariables = {
          HOME = home;
          USER = config.home.username;
        };
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 30;
        ProcessType = "Background";
        StandardOutPath = "${home}/.local/state/signet.log";
        StandardErrorPath = "${home}/.local/state/signet.log";
      };
    };
  };
}
