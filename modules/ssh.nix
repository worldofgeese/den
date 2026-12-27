{
  den,
  oracleHost,
  ...
}: {
  den.aspects.ssh.homeManager = {
    config,
    lib,
    ...
  }: let
    # The pinned host keys. paphos's operations use the same file.
    hostKeys = import ./_host-keys.nix;
    # The ssh aspect must also evaluate for a home without the Rex module.
    rex = config.programs.rex or null;
    rexGuard = rex != null && rex.enable && rex.package != null;
  in {
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;
      # The Rex guard must come before any Host block, so an Include carries
      # it. The account's own guard (written by `rex terminfo setup`) comes
      # first. ssh skips an included file that does not exist. The packaged
      # guard is a copy, because OpenSSH 10.5p1 refuses an Include under
      # /nix/store (bead home-manager-0ig9).
      includes = lib.mkIf rexGuard ["~/.config/rex/ssh_config" "~/.ssh/rex-guard.conf"];
      settings = {
        "*" = {
          ControlMaster = "auto";
          # Without a ControlPath nothing is actually multiplexed: every
          # connection re-authenticates and bursts of them trip the agent.
          ControlPath = "~/.ssh/cm/%r@%h:%p";
          ControlPersist = "4h";
          # A blackholed path leaves the master socket ESTABLISHED, and
          # `ssh -O check` reports a running master while every muxed channel
          # hangs.  These probes bound detection at about 90 s (30 s x 3), so
          # the master dies instead of wedging gopass's git pull.
          ServerAliveInterval = "30";
          ServerAliveCountMax = "3";
          TCPKeepAlive = "yes";
          ConnectTimeout = "10";
          # The second file holds the pinned keys. ssh adds a newly seen key
          # to the first file only.
          UserKnownHostsFile = "~/.ssh/known_hosts ~/.ssh/known_hosts.den";
          # The passphrase-less transfer key is the only identity ssh may offer,
          # and the agent is never consulted. Before this, ssh offered the
          # gpg-agent RSA key; when gpg-agent refused to sign (it does, under
          # load) ssh fell back to asking for that key's passphrase, so a
          # pinentry dialog appeared in the middle of unattended work.
          IdentityFile = "~/.ssh/id_bulk_ed25519";
          IdentitiesOnly = true;
          IdentityAgent = "none";
          AddKeysToAgent = "no";
          BatchMode = "yes";
          NumberOfPasswordPrompts = 0;
          PreferredAuthentications = "publickey";
        };
        "github.com" = {
          HostName = "github.com";
          User = "git";
        };

        # --- Tailnet hosts (MagicDNS: *.hound-celsius.ts.net) ---
        loving-kypris = {
          HostName = "loving-kypris.hound-celsius.ts.net";
          User = "worldofgeese";
        };
        mahakala = {
          HostName = "mahakala.hound-celsius.ts.net";
          User = "worldofgeese";
        };
        paphos = {
          HostName = "paphos.hound-celsius.ts.net";
          User = "kypris";
        };
        mother = {
          HostName = "mother.hound-celsius.ts.net";
          Port = 2235;
          User = "taohansen";
        };
        oracle = {
          HostName = "oracle.hound-celsius.ts.net";
          User = "nixos";
        };
        "oracle-public" = {
          # oracle.json owns the public IP; terraform/oracle/reserved_ip.tf is its
          # upstream source of truth.
          HostName = oracleHost.publicIp;
          User = oracleHost.deployUser;
        };
        pixel-fold = {
          HostName = "google-pixel-fold.hound-celsius.ts.net";
          Port = 8022;
          User = "nix-on-droid";
        };
        desktop = {
          HostName = "desktop-6071t21.hound-celsius.ts.net";
          # The Windows account (whoami: desktop-6071t21\taoha).
          User = "taoha";
        };
      };
    };

    # https://github.com/nix-community/home-manager/issues/322
    # OpenSSH rejects config when the resolved symlink path traverses
    # group-writable directories (/nix/store is root:nixbld g+w).
    # Replace the symlink with a copy after link generation.
    home.file.".ssh/config".force = true;

    # ssh does not create the ControlPath directory. Without it every
    # connection fails with "unix_listener: cannot bind to path" (seen on
    # M-02877 on 2026-12-11).
    home.activation.sshControlDir = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run mkdir -p -m 700 "$HOME/.ssh/cm"
    '';

    # The pinned keys, for the names that the aliases above connect to. On
    # 2026-10-30 `ssh oracle` failed with "Host key verification failed":
    # known_hosts had oracle's key only under its tailnet address. A pinned
    # host needs no first-use prompt, and a changed key fails the connection.
    # ssh reads a known-hosts file through a store link; only the config
    # file must be a copy.
    home.file.".ssh/known_hosts.den".text = ''
      paphos.hound-celsius.ts.net ${hostKeys.paphos}
      oracle.hound-celsius.ts.net,${oracleHost.publicIp} ${hostKeys.oracle}
    '';

    # The copy of the packaged Rex guard that the Include above reads.
    home.activation.installRexGuard = lib.mkIf rexGuard (lib.hm.dag.entryAfter ["writeBoundary"] ''
      run install -d -m 0700 "$HOME/.ssh"
      run install -m 0600 ${rex.package}/share/rex/ssh_config.d/50-rex.conf "$HOME/.ssh/rex-guard.conf"
    '');

    home.activation.installSSHConfig = lib.hm.dag.entryAfter ["linkGeneration"] ''
      run install -d -m 0700 "$HOME/.ssh"
      if [ -L "$HOME/.ssh/config" ]; then
        src="$(readlink -f "$HOME/.ssh/config")"
        run rm -f "$HOME/.ssh/config"
        run install -m 0600 "$src" "$HOME/.ssh/config"
      fi
    '';
  };

  den.aspects.ssh-server.nixos = {...}: {
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "no";
      };
    };
    services.tailscale.enable = true;
  };
}
