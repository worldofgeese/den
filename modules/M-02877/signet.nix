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
    signet = pkgs.runCommand "signet-${version}" {} ''
      install -Dm755 ${pkgs.fetchurl {
        url = "https://github.com/worldofgeese/signetai/releases/download/v${version}/signet-darwin-arm64";
        hash = "sha256-ho1TCz0R9rLz0uANBAuLuy/O7VZ/p0oj4LolzfIuciw=";
      }} $out/bin/signet
    '';

    # The daemon's own start step. Each run:
    # - snapshots signet.db with sqlite's online backup when the pinned version
    #   differs from the last one that started, so a schema migration in a new
    #   release can be undone (keep the snapshot until the new version is known
    #   good);
    # - turns off Signet's self-update. agent.yaml ships `auto_install: true`
    #   on the nightly channel, which would replace the pin with whatever
    #   nightly is current. den moves the version instead.
    signetDaemon = pkgs.writeShellApplication {
      name = "signet-daemon";
      runtimeInputs = [pkgs.sqlite pkgs.gnused pkgs.coreutils];
      text = ''
        agents=${lib.escapeShellArg agentsDir}
        marker="$agents/.den-signet-version"
        if [ -f "$agents/data/signet.db" ] && [ "$(cat "$marker" 2>/dev/null)" != ${lib.escapeShellArg version} ]; then
          snap="${home}/.agents-snapshots/$(date +%Y%m%dT%H%M%S)-before-${version}"
          mkdir -p "$snap"
          sqlite3 "$agents/data/signet.db" ".backup '$snap/signet.db'"
          echo "signet-daemon: snapshot of signet.db in $snap" >&2
        fi
        if [ -f "$agents/agent.yaml" ]; then
          sed -i 's/^\(  auto_install:\) true$/\1 false/' "$agents/agent.yaml"
        fi
        printf '%s\n' ${lib.escapeShellArg version} > "$marker"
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
