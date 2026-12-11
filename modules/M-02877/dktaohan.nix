{den, ...}: {
  den.aspects.dktaohan = {
    homeManager = {
      pkgs,
      lib,
      config,
      ...
    }: let
      # Nix signs apps ad hoc, so macOS privacy grants (App Management, Full
      # Disk Access) are pinned to one build's cdhash and silently reset on the
      # next rebuild. This re-signs Home Manager's app copies with a local
      # certificate so grants survive; `hm-app-signing heal` (or
      # `just heal-app-permissions`) is the one-command repair.
      hmAppSigning = pkgs.writeShellApplication {
        name = "hm-app-signing";
        # Everything not under /usr: Home Manager activation runs with a minimal
        # PATH (no awk), which killed the first deploy with exit 127.
        runtimeInputs = with pkgs; [openssl secretspec coreutils gawk gnused gnugrep];
        text = builtins.readFile ../../scripts/hm-app-signing.sh;
      };

      # GitHub has this key of worldofgeese as an authentication key and as
      # the SSH signing key. Of the deploy targets, only this Mac holds it.
      githubKey = "~/.ssh/my_ssh_key";
    in {
      # After copyApps: it rsyncs the ad-hoc build back over the app on every
      # activation. A failing step aborts the rest of nix-darwin activation, so
      # --activation turns expected failures into warnings and the `||` catches
      # anything unexpected (a missing tool did exactly that on 2026-09-24).
      home.activation.signHomeManagerApps = lib.hm.dag.entryAfter ["copyApps"] ''
        run ${lib.getExe hmAppSigning} sign --activation ||
          echo "hm-app-signing: warning: signing failed; run 'hm-app-signing heal'" >&2
      '';

      programs.home-manager.enable = true;
      xdg.enable = true;
      fonts.fontconfig.enable = true;

      home.sessionVariables = {
        EDITOR = "zed";
        # Global npm installs (`npm install -g`) default their prefix to
        # the Nix-store node path, which is read-only. Point npm at
        # ~/.local, which is already on PATH via home.sessionPath below.
        NPM_CONFIG_PREFIX = "$HOME/.local";
        # Each dagger command uses the podman engine that `just dagger-check`
        # makes. The CLI's default engine runs in Apple's container runtime,
        # where it does not start (dagger/dagger#13857), and the CLI then
        # waits without an error. The CLI also waits without an error when
        # this container is missing, so run `just dagger-check` once first.
        # The container restarts by itself after that.
        DAGGER_ENGINE = "container+podman://den-dagger-engine";
      };

      home.sessionPath = [
        "${config.home.profileDirectory}/bin"
        "$HOME/bin"
        # Homebrew: dolt, rtk, podman, container and age-plugin-se. bd is not
        # from Homebrew: ~/bin/bd wraps the BTS companion's ~/.local/bin/bd.
        "/opt/homebrew/bin"
        "$HOME/.local/bin"
        "$HOME/.cargo/bin"
        "$HOME/.local/share/pnpm/bin"
        "$HOME/.dotnet/tools"
        # bao compiles to $HOME/.bun/bin (hardcoded in its build script);
        # `bun add -g` puts everything else in $HOME/.cache/.bun/bin.
        "$HOME/.bun/bin"
        "$HOME/.cache/.bun/bin"
      ];

      home.shellAliases = {
        catp = "bat -P";
        cat = "bat";
        du = "dust";
        df = "duf";
        ps = "procs";
        find = "fd";
      };

      home.packages = with pkgs; [
        hmAppSigning
        alejandra
        nh
        headsetcontrol
        texliveSmall
        vale
        pnpm
        rustup
        cargo-update
        saml2aws
        # LEGO/devrel-infra: deploy.sh in aws-chorus, aws-tfh and aws-signet
        # copies images with crane, and each project's scripts/connect.sh needs
        # the Session Manager plugin.
        crane
        ssm-session-manager-plugin
        kubernetes-helm
        helm-dashboard
        fluxcd
        docker-compose
        podman-compose
        devpod
        odo
        # secretspec moved to shared-devtools.nix -- mahakala needs it too
        ripgrep
        cheat
        exercism
        fd
        dust
        duf
        procs
        sd
        tokei
        bandwhich
        grex
        hyperfine
        nerd-fonts.fira-code
        freeciv
        agent-token-dashboard
      ];

      programs.git = {
        enable = true;
        # The owner wants a signature on every commit and tag. This aspect sets
        # the signing key, because on a deploy target without the key each
        # commit fails.
        #
        # The key is the path of the public key file. If the SSH agent does
        # not hold the key, for example after a restart, ssh-keygen reads the
        # private key file. With the public key text, git gives ssh-keygen -U,
        # and then each commit needs the agent.
        signing = {
          format = "ssh";
          key = "${githubKey}.pub";
          signByDefault = true;
          # git verifies an SSH signature only against this list of signers.
          allowedSigners = "tao.hansen@lego.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAbIQYGvgicAePeJgXJY2wTFMjna8zHSIfqppFB0edOV";
        };
        settings = {
          user.name = "Tao Hansen";
          user.email = "tao.hansen@lego.com";
          feature.manyFiles = true;
          aliases = {
            pushall = "!git remote | xargs -L1 git push --all";
            graph = "log --decorate --oneline --graph";
            add-nowhitespace = "!git diff -U0 -w --no-color | git apply --cached --ignore-whitespace --unidiff-zero -";
          };
          lfs.enable = true;
        };
      };

      # Terminal programs (delta, fzf, tmux, wezterm, btop, neovim, lf, lazygit,
      # dircolors) come from den.aspects.terminal. Only macOS overrides below.

      programs.direnv.silent = true;

      programs.eza = {
        enable = true;
        icons = "auto";
        git = true;
        extraOptions = [
          "--group-directories-first"
          "--header"
        ];
      };

      programs.bat.config.theme = "Dracula";

      programs.awscli.enable = true;

      programs.atuin = {
        enable = true;
        settings = {
          # Sync history and Atuin Threads with mahakala (same atuin.sh account).
          auto_sync = true;
          sync_address = "https://api.atuin.sh";
          search_mode = "fuzzy";
          filter_mode = "global";
          style = "compact";
          show_help = false;
          show_tabs = false;
          enter_accept = true;
        };
      };

      # macOS-specific WezTerm: CMD keybindings + background blur
      programs.wezterm.extraConfig = lib.mkForce ''
        local wezterm = require 'wezterm'
        local config = wezterm.config_builder()
        config.color_scheme = 'Dracula (Official)'
        config.font = wezterm.font_with_fallback({
          { family = 'FiraCode Nerd Font', weight = 'Regular' },
          'Fira Code',
        })
        config.font_size = 14.0
        config.line_height = 1.1
        config.window_padding = { left = 12, right = 12, top = 12, bottom = 12 }
        config.window_decorations = 'RESIZE'
        config.window_background_opacity = 0.95
        config.macos_window_background_blur = 20
        config.use_fancy_tab_bar = true
        config.hide_tab_bar_if_only_one_tab = true
        config.tab_max_width = 32
        config.default_cursor_style = 'BlinkingBar'
        config.cursor_blink_rate = 500
        config.scrollback_lines = 10000
        -- WezTerm's built-in agent proxy replaces SSH_AUTH_SOCK with a symlink named
        -- after the GUI process (~/.local/share/wezterm/agent.<pid>). Long-lived
        -- programs started from a pane (rex, tmux, agents) keep that path after
        -- WezTerm restarts, and then every ssh and Dagger call fails with a dead
        -- agent. Keep the system agent socket instead: it lives for the whole
        -- login session.
        config.mux_enable_ssh_agent = false
        config.keys = {
          { key = 'd', mods = 'CMD', action = wezterm.action.SplitHorizontal({ domain = 'CurrentPaneDomain' }) },
          { key = 'd', mods = 'CMD|SHIFT', action = wezterm.action.SplitVertical({ domain = 'CurrentPaneDomain' }) },
          { key = 'w', mods = 'CMD', action = wezterm.action.CloseCurrentPane({ confirm = true }) },
          { key = 'k', mods = 'CMD', action = wezterm.action.ClearScrollback('ScrollbackAndViewport') },
        }
        return config
      '';

      programs.nushell = {
        enable = true;
        loadSessionVariables = true;
        settings = {
          show_banner = false;
          completions.external = {
            enable = true;
            max_results = 100;
          };
          rm.always_trash = true;
          table = {
            mode = "rounded";
            index_mode = "auto";
          };
        };
      };

      programs.starship = {
        enable = true;
        enableNushellIntegration = true;
        settings = let
          lang = fg: symbol: {
            inherit symbol;
            style = "bg:color_purple fg:${fg}";
            format = "[ $symbol($version) ](bg:color_purple fg:${fg})";
          };
        in {
          "$schema" = "https://starship.rs/config-schema.json";
          format = lib.concatStrings [
            "[](color_bg)"
            "$os"
            "$username"
            "[](bg:color_purple fg:color_bg)"
            "$directory"
            "[](fg:color_purple bg:color_pink)"
            "$git_branch"
            "$git_status"
            "$git_state"
            "[](fg:color_pink bg:color_cyan)"
            "$nodejs"
            "$rust"
            "$python"
            "$golang"
            "$bun"
            "$dotnet"
            "$package"
            "[](fg:color_cyan bg:color_green)"
            "$nix_shell"
            "$direnv"
            "$docker_context"
            "$kubernetes"
            "$aws"
            "[](fg:color_green bg:color_comment)"
            "$time"
            "[ ](fg:color_comment)"
            "$line_break"
            "$cmd_duration"
            "$character"
          ];
          palette = "dracula";
          palettes.dracula = {
            color_fg = "#f8f8f2";
            color_bg = "#282a36";
            color_current = "#44475a";
            color_comment = "#6272a4";
            color_cyan = "#8be9fd";
            color_green = "#50fa7b";
            color_orange = "#ffb86c";
            color_pink = "#ff79c6";
            color_purple = "#bd93f9";
            color_red = "#ff5555";
            color_yellow = "#f1fa8c";
          };
          os = {
            disabled = false;
            style = "bg:color_bg fg:color_fg";
            symbols.Macos = "🍎";
          };
          username = {
            show_always = true;
            style_user = "bg:color_bg fg:color_fg";
            style_root = "bg:color_bg fg:color_red";
            format = "[ $user ]($style)";
          };
          directory = {
            style = "bg:color_purple fg:color_fg";
            format = "[ $path ]($style)";
            truncation_length = 4;
            truncation_symbol = "…/";
            truncate_to_repo = true;
          };
          git_branch = {
            symbol = "🌿";
            style = "bg:color_pink fg:color_bg";
            format = "[ $symbol $branch ](bg:color_pink fg:color_bg)";
          };
          git_status = {
            style = "bg:color_pink fg:color_bg";
            format = "[($all_status$ahead_behind )](bg:color_pink fg:color_bg)";
          };
          git_state = {
            style = "bg:color_pink fg:color_bg";
            format = "[$state( $progress_current/$progress_total) ](bg:color_pink fg:color_bg)";
          };
          nodejs = lang "color_bg" "🟢";
          rust = lang "color_bg" "🦀";
          python = lang "color_bg" "🐍";
          golang = lang "color_bg" "🐹";
          bun = lang "color_bg" "🧅";
          dotnet = lang "color_bg" "🟣";
          package = {
            style = "bg:color_cyan fg:color_bg";
            format = "[ 📦$version ](bg:color_cyan fg:color_bg)";
          };
          nix_shell = {
            style = "bg:color_green fg:color_bg";
            format = "[ ❄️ $state( \\($name\\)) ](bg:color_green fg:color_bg)";
          };
          direnv = {
            disabled = false;
            style = "bg:color_green fg:color_bg";
            format = "[ 📂direnv ](bg:color_green fg:color_bg)";
          };
          docker_context = {
            symbol = "🐳";
            style = "bg:color_green fg:color_bg";
            format = "[ $symbol$context ](bg:color_green fg:color_bg)";
          };
          kubernetes = {
            disabled = false;
            symbol = "☸️";
            style = "bg:color_green fg:color_bg";
            format = "[ $symbol$context(/$namespace) ](bg:color_green fg:color_bg)";
          };
          aws = {
            symbol = "☁️";
            style = "bg:color_green fg:color_bg";
            format = "[ $symbol$profile(/$region) ](bg:color_green fg:color_bg)";
          };
          time = {
            disabled = false;
            time_format = "%H:%M";
            style = "bg:color_comment fg:color_fg";
            format = "[ 🕐$time ](bg:color_comment fg:color_fg)";
          };
          line_break.disabled = false;
          cmd_duration = {
            min_time = 2000;
            format = "⏱️ [$duration]($style) ";
            style = "bold color_yellow";
          };
          character = {
            success_symbol = "[❯](bold color_green)";
            error_symbol = "[❯](bold color_red)";
            vimcmd_symbol = "[❮](bold color_purple)";
          };
        };
      };

      programs.gh = {
        enable = true;
        gitCredentialHelper.enable = true;
        settings = {
          git_protocol = "ssh";
          prompt = "enabled";
          editor = "zed";
        };
        # gh-stack: stacked PRs (`gh stack link/merge`); `gh extension install`
        # cannot write here because the extensions dir is a store symlink.
        extensions = with pkgs; [gh-dash gh-stack];
      };

      programs.topgrade = {
        enable = true;
        settings = {
          misc = {
            assume_yes = true;
            disable = [
              "nix"
              "home_manager"
              "brew_formula"
              "brew_cask"
              "bun"
              "bun_packages"
              "node"
              "bob"
              "helm"
              "github_cli_extensions"
              "rustup"
              "pi"
              "claude_code"
              # Each re-implements an updater that already runs: VS Code,
              # Insiders and Cursor auto-update extensions themselves, and
              # Intune manages Microsoft AutoUpdate (HowToCheck =
              # AutomaticDownload). Together ~2 min per run, plus a Node
              # DEP0169 warning from each editor CLI.
              "vscode"
              "vscode_insiders"
              "cursor"
              "microsoft_office"
              # macOS updates: `softwareupdate --install` needs an admin
              # password, which an unattended run cannot give (it hung at
              # "Password:" on 2026-09-29 for Tahoe 26.7.1), and Jamf + Nudge
              # own OS updates on this managed Mac.
              "system"
              # topgrade 17.15.0 adds a Tailscale step that runs `sudo
              # tailscale update`. M-02877 uses the standalone Tailscale app
              # (io.tailscale.ipn.macsys), and on that app the command exits 1:
              # "The 'update' command is not supported on this platform".
              # Sparkle in the app installs Tailscale updates. The step also
              # asks for the sudo password, which an unattended run cannot give.
              "tailscale"
              # Replaced by the guarded updater below so M-02877 shares backup,
              # loud failure detection, and ambient GIT_CONFIG_* sanitization
              # with workstation.nix. --allow-unchecked permits user-authored
              # local skills (sourceType: "local") without failing the run.
              "skills"
            ];
            set_title = true;
          };
          commands = {
            # Separate steps on purpose. Attrset order puts "Den pull" first,
            # so the checkout gets origin/main before the deploy, but a forge
            # outage fails only its own step. The flake inputs change only
            # through the nightly bump PR (.github/workflows/bump.yml), so
            # topgrade deploys only commits that CI checked (den#60).
            "Den pull" = "cd ~/.config/home-manager && git pull --ff-only origin main";
            "Nix-Darwin via Justfile" = "cd ~/.config/home-manager && just deploy-darwin";
            "Skills" = "node ${../../scripts/topgrade-agent-skills.mjs} --allow-unchecked";
            # The tincan-upgrade launchd agent below runs the same script
            # every 6h; this step only makes a manual topgrade current too.
            "Agent Tincan" = "bash ${../tincan-upgrade.sh}";
          };
        };
      };

      # Keeps ~/.local/bin/tincan at the relay's release (`tincan upgrade`)
      # and restarts any com.agenttincan.listen.* agent afterwards, so pi-mac
      # never lags the relay. Topgrade alone ran only when started by hand.
      launchd.agents.tincan-upgrade = {
        enable = true;
        config = {
          Label = "com.dktaohan.tincan-upgrade";
          ProgramArguments = ["/bin/bash" "${../tincan-upgrade.sh}"];
          EnvironmentVariables = {
            HOME = config.home.homeDirectory;
            # gh and curl for the bootstrap; launchd's PATH has neither.
            PATH = "${config.home.homeDirectory}/.local/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/opt/homebrew/bin:/usr/bin:/bin";
          };
          RunAtLoad = true;
          StartInterval = 21600;
          ProcessType = "Background";
          StandardOutPath = "${config.home.homeDirectory}/.local/state/tincan-upgrade.log";
          StandardErrorPath = "${config.home.homeDirectory}/.local/state/tincan-upgrade.log";
        };
      };

      # SSH base config (settings for *, github.com, fleet hosts) comes from
      # den.aspects.ssh. Only macOS-specific overrides here.
      programs.ssh.settings = {
        "github.com".IdentityFile = githubKey;
      };

      # `Host *` offers ~/.ssh/id_bulk_ed25519 only. This Mac has no transfer
      # key of its own: its passphrase-less key is my_ssh_key, which every
      # fleet host already authorizes. Without the link, every tailnet ssh
      # failed with "no such identity" and "Permission denied" (2026-12-11).
      # An existing file is left alone, so a real transfer key wins.
      home.activation.sshBulkKey = lib.hm.dag.entryAfter ["writeBoundary"] ''
        for f in id_bulk_ed25519 id_bulk_ed25519.pub; do
          if [ ! -e "$HOME/.ssh/$f" ] && [ ! -L "$HOME/.ssh/$f" ]; then
            run ln -s "''${f/id_bulk_ed25519/my_ssh_key}" "$HOME/.ssh/$f"
          fi
        done
      '';

      programs.zsh.dotDir = "${config.xdg.configHome}/zsh";
      programs.zsh.profileExtra = ''
        [ -r ~/.nix-profile/etc/profile.d/nix.sh ] && source  ~/.nix-profile/etc/profile.d/nix.sh
        export XCURSOR_PATH=$XCURSOR_PATH:/usr/share/icons:~/.local/share/icons:~/.icons:~/.nix-profile/share/icons
      '';
      # A Rex block starts with the Rex server's environment, which is as old
      # as the server, __HM_SESS_VARS_SOURCED included. Home Manager's
      # source-once guard then skips the current session variables, so each
      # block misses everything set since the server started. Load the current
      # file once per block; nested shells in the same block keep the guard.
      programs.zsh.envExtra = ''
        if [[ -n ''${REX_BLOCK-} && ''${__DEN_REX_BLOCK-} != "$REX_BLOCK" ]]; then
          export __DEN_REX_BLOCK="$REX_BLOCK"
          unset __HM_SESS_VARS_SOURCED
          . "${config.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh"
        fi
      '';
      programs.zsh.initContent = ''
        # Homebrew's GitHub API token is gh's own token. gh reads it from the
        # login keychain through Apple's /usr/bin/security, whose identity never
        # changes, so this never raises a keychain dialog. (A copy in secretspec
        # did: it fell through to a keychain item whose ACL trusted one
        # secretspec build, so each rebuild prompted.)
        if [ -z "''${HOMEBREW_GITHUB_API_TOKEN:-}" ] && command -v gh &>/dev/null; then
          token="$(gh auth token 2>/dev/null || true)"
          [ -z "$token" ] || export HOMEBREW_GITHUB_API_TOKEN="$token"
          unset token
        fi

        # Tokens that used to sit inline in ~/.claude/settings.json `env`, which
        # leaked them into every settings backup and agent transcript. Claude
        # Code's env block cannot run commands, so the shell resolves them
        # instead: mdc (Confluence) and ctx7 read these from the environment.
        if command -v secretspec &>/dev/null; then
          for secret_name in CONFLUENCE_API_TOKEN CONTEXT7_API_KEY; do
            if [ -z "''${(P)secret_name:-}" ]; then
              secret_value="$(secretspec get -f "$HOME/.config/home-manager/secretspec.toml" "$secret_name" --reason "zsh session env for $secret_name" 2>/dev/null || true)"
              [ -n "$secret_value" ] && export "$secret_name=$secret_value"
            fi
          done
          unset secret_name secret_value
        fi
      '';
      programs.zsh.enable = true;
    };
  };
}
