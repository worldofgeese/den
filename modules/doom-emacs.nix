{
  den,
  gateway,
  inputs,
  ...
}: {
  den.aspects.doom-emacs = {
    homeManager = {
      pkgs,
      config,
      lib,
      ...
    }: let
      # agent-shell uses the same address as the CLI harnesses: headroom's
      # loopback URL on M-02877, and the gateway's /anthropic endpoint on
      # mahakala. modules/agent-providers.nix gives the reason for the split.
      # Both addresses come from gateway.json.
      gatewayBaseUrl =
        if pkgs.stdenv.hostPlatform.isDarwin
        then gateway.headroom.loopbackUrl "M-02877"
        else gateway.anthropicUrl;
      # Printed on stdout and resolved when an agent process starts.
      gatewayKeyCommand = gateway.keyCommand config.home.homeDirectory;
      # Claude Code model ids published by LEGO AI Model Gateway.
      slots = {
        opus = "eu.anthropic.claude-opus-5-5";
        sonnet = "eu.anthropic.claude-sonnet-5-5";
        haiku = "eu.anthropic.claude-haiku-4-5-20251001-v1:0";
      };
      # Neomacs (reports emacs-version 31.1) on Linux. Pinned to v0.0.21, the
      # newest build in eval-exec.cachix.org (it publishes release tags only).
      # Two v0.0.20 gaps are papered over here without touching the cached
      # derivation: it ships no meta.platforms, which nixpkgs' Emacs wrapper
      # reads, and under --script it leaves -Q in command-line-args-left and
      # then fails on it ("Unknown option -Q"). Doom-unstraightened runs
      # `emacs -Q --batch --script` for every package, so the wrapper drops -Q
      # when --script is present (--script already implies batch, no init).
      neomacsRaw = inputs.neomacs.packages.${pkgs.stdenv.hostPlatform.system}.default;
      dropQUnderScript = bin:
        pkgs.writeShellScript "neomacs-${bin}" ''
          # Until v0.0.22 the Cranelift JIT logs every compiled function's IR at
          # INFO, and the packaged wrapper exports RUST_LOG=info, so each launch
          # wrote ~1 MB of raw CLIF to stdout (eval-exec/neomacs#865, fixed on
          # main in 788754a366). Warnings and errors keep printing.
          export RUST_LOG="''${RUST_LOG:-warn}"
          for a in "$@"; do
            case "$a" in
              -script | --script)
                args=()
                for b in "$@"; do [ "$b" = -Q ] || args+=("$b"); done
                exec ${neomacsRaw}/bin/${bin} "''${args[@]}"
                ;;
            esac
          done
          exec ${neomacsRaw}/bin/${bin} "$@"
        '';
      neomacs = pkgs.symlinkJoin {
        pname = "neomacs";
        # src: the Emacs wrapper reads emacs.src (C-source lookup); unused here.
        inherit (neomacsRaw) version src;
        paths = [neomacsRaw];
        # v0.0.20 has no setup hook (later Neomacs copies nixpkgs'), so install
        # GNU Emacs's: it puts each dependency's site-lisp on EMACSLOADPATH while
        # elisp packages byte-compile, else they cannot load their deps.
        # symlinkJoin skips fixupPhase, so a setupHook attribute would be lost.
        postBuild = ''
          install -Dm644 ${pkgs.emacs.setupHook} $out/nix-support/setup-hook
          rm $out/bin/neomacs $out/bin/emacs
          ln -s ${dropQUnderScript "neomacs"} $out/bin/neomacs
          ln -s neomacs $out/bin/emacs
          # GNU installs bin/emacs-VERSION and Doom-unstraightened's wrapper
          # deletes `emacs-*`, failing on an empty match; 31.1 is the
          # emacs-version Neomacs reports. v0.0.21 ships emacs-31.1 itself
          # (upstream issue eval-exec/neomacs#747), so drop theirs first.
          rm -f $out/bin/emacs-31.1
          ln -s neomacs $out/bin/emacs-31.1
        '';
        passthru = neomacsRaw.passthru or {};
        meta = neomacsRaw.meta // {platforms = lib.platforms.linux;};
      };
    in {
      imports = [inputs.nix-doom-emacs-unstraightened.homeModule];

      programs.doom-emacs = {
        enable = true;
        # doom.d is not copied verbatim: the agent-shell module needs the model
        # gateway's address and a key-lookup command, and neither may be a
        # literal in tracked elisp. --replace-fail makes a renamed or dropped
        # placeholder a build error instead of a silent miss.
        doomDir = pkgs.runCommandLocal "doom-dir" {} (''
            cp -r ${./doom.d} $out
            chmod -R u+w $out
            substituteInPlace $out/modules/tools/agent-shell/config.el \
              --replace-fail '@GATEWAY_BASE_URL@' ${lib.escapeShellArg gatewayBaseUrl} \
              --replace-fail '@GATEWAY_KEY_COMMAND@' ${lib.escapeShellArg gatewayKeyCommand} \
              --replace-fail '@GATEWAY_OPUS_MODEL@' ${lib.escapeShellArg slots.opus} \
              --replace-fail '@GATEWAY_SONNET_MODEL@' ${lib.escapeShellArg slots.sonnet} \
              --replace-fail '@GATEWAY_HAIKU_MODEL@' ${lib.escapeShellArg slots.haiku}
          ''
          # Neomacs keeps its own nixpkgs pin (for its cache), so it runs on an
          # older glibc than den's packages. reader's render-core.so links den's
          # mupdf, which needs GLIBC_2.43, so module-load fails ("dlopen
          # failed"); vterm's module needs nothing that new and loads. Linux
          # disables reader, and Doom's use-package! skips its config.
          + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
            substituteInPlace $out/packages.el \
              --replace-fail '(package! reader' '(package! reader :disable t'
          '');
        # Doom's generated profile init is version-stamped
        # (profile/nix/0/init.MAJOR.MINOR.el) and only loaded when the file name
        # matches the running Emacs, so this must track the Emacs the launcher
        # below execs. Darwin runs Homebrew Emacs Plus (31.1), Linux runs the
        # nix build directly.
        emacs =
          if pkgs.stdenv.hostPlatform.isDarwin
          then pkgs.emacs31
          else neomacs;
        provideEmacs = false;
        extraBinPackages =
          (with pkgs; [
            ripgrep
            fd
            gnupg
            unzip
            # ispell.el shells out to one of these; without them every
            # spell-check call fails with "No plain word-list found" because
            # ispell-program-name is unset and no dictionary is installed.
            # aspellWithDicts is required: a separate aspellDicts.en is not on
            # aspell's data-dir, so plain aspell would see no dictionaries.
            (aspellWithDicts (dicts: [dicts.en]))
          ])
          ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.pinentry-gnome3];
        emacsPackageOverrides = eself: esuper: let
          addAgentShellDep = pkg:
            pkg.overrideAttrs (old: {
              packageRequires = (old.packageRequires or []) ++ [eself.agent-shell];
            });
          emacs-reader-src = pkgs.fetchFromGitea {
            domain = "codeberg.org";
            owner = "MonadicSheep";
            repo = "emacs-reader";
            rev = "0.3.2";
            hash = "sha256-rZ+1PgRS68QN0yXdYyEJafJmbCceaKeDQhT+GfsPiFA=";
          };
        in {
          reader = eself.melpaBuild {
            pname = "emacs-reader";
            ename = "reader";
            version = "0.3.2";
            src = emacs-reader-src;
            postPatch =
              ''
                substituteInPlace reader.el \
                  --replace-fail "(add-to-list 'body 'progn)" "(push 'progn body)" \
                  --replace-fail "(add-to-list 'arglist 'list)" "(push 'list arglist)"
              ''
              + lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
                substituteInPlace Makefile \
                  --replace-fail 'else ifeq ($(OS_NAME),Darwin)' 'else ifeq ($(OS_NAME),DisabledDarwinBranch)'
              '';
            files = ''(:defaults "render-core.so")'';
            nativeBuildInputs = [pkgs.pkg-config pkgs.gnumake];
            buildInputs = [pkgs.mupdf];
            preBuild =
              ''
                make clean all USE_PKGCONFIG=yes CC=cc
              ''
              + lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
                cp render-core.dylib render-core.so
              '';
          };
          agent-shell-manager = addAgentShellDep esuper.agent-shell-manager;
          agent-shell-sidebar = addAgentShellDep esuper.agent-shell-sidebar;
          agent-shell-bookmark = addAgentShellDep esuper.agent-shell-bookmark;
          agent-shell-notifications = (addAgentShellDep esuper.agent-shell-notifications).overrideAttrs (old: {
            postPatch =
              (old.postPatch or "")
              + ''
                rm -f agent-shell-notifications-knockknock.el
              '';
          });
          agent-shell-org-transcript = addAgentShellDep esuper.agent-shell-org-transcript;
          ob-agent-shell = addAgentShellDep esuper.ob-agent-shell;
          agent-recall = addAgentShellDep esuper.agent-recall;
          agent-review = esuper.agent-review.overrideAttrs (old: {
            packageRequires = (old.packageRequires or []) ++ [eself.agent-shell eself.acp];
          });
          meta-agent-shell = esuper.meta-agent-shell.overrideAttrs (old: {
            packageRequires = (old.packageRequires or []) ++ [eself.agent-shell eself.shell-maker];
          });
        };
      };

      home.file = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        # Override Guix system's emacs.desktop so GNOME launches our wrapper.
        ".local/share/applications/emacs.desktop".text = ''
          [Desktop Entry]
          Name=Emacs
          GenericName=Text Editor
          Comment=Edit text
          MimeType=text/english;text/plain;text/x-makefile;text/x-c++hdr;text/x-c++src;text/x-chdr;text/x-csrc;text/x-java;text/x-moc;text/x-pascal;text/x-tcl;text/x-tex;application/x-shellscript;text/x-c;text/x-c++;
          Exec=emacs %F
          Icon=emacs
          Type=Application
          Terminal=false
          Categories=Development;TextEditor;
          StartupNotify=true
          StartupWMClass=Emacs
        '';
        # Neomacs v0.0.20's daemon cannot open GUI client frames, so Emacs runs
        # as a single GUI instance. Hide Guix's "Emacs (Client)" entry, whose
        # `emacsclient -a ""` would start a daemon and fail on a TTY frame.
        ".local/share/applications/emacsclient.desktop".text = ''
          [Desktop Entry]
          Type=Application
          Name=Emacs (Client)
          Hidden=true
        '';
      };

      home.packages = let
        emacsPkg = config.programs.doom-emacs.finalEmacsPackage;
        emacsFontconfig = pkgs.writeText "emacs-fonts.conf" ''
          <?xml version="1.0"?>
          <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
          <fontconfig>
            <dir>${pkgs.noto-fonts}/share/fonts/noto</dir>
            <dir>${pkgs.nerd-fonts.fira-code}/share/fonts</dir>
            <dir>${pkgs.nerd-fonts.symbols-only}/share/fonts</dir>
            <include ignore_missing="yes">${config.home.homeDirectory}/.config/fontconfig/fonts.conf</include>
            <cachedir prefix="xdg">fontconfig</cachedir>
          </fontconfig>
        '';
        # Community Doom icon shipped by Emacs Plus: Doom demon plus Emacs glyph.
        doomIcon = pkgs.fetchurl {
          url = "https://raw.githubusercontent.com/d12frosted/homebrew-emacs-plus/fc02ca5435498272b5221a228bc5676ef7b4672c/community/icons/modern-doom3/icon.icns";
          hash = "sha256-8IATmQrht98Zmfcg2mrWLFYD7PxM2LXsfjJtNt+PHok=";
        };
      in [
        (pkgs.runCommand "doom-emacs-wrapped" {
            nativeBuildInputs = lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.makeBinaryWrapper];
          } ''
            mkdir -p $out/bin $out/share
            ${
              if pkgs.stdenv.hostPlatform.isDarwin
              then ''
                cat >$out/bin/emacs <<'EOF'
                #!${pkgs.runtimeShell}
                unset EMACSLOADPATH
                export PATH="${config.home.profileDirectory}/bin:${lib.concatStringsSep ":" config.home.sessionPath}:$PATH"
                # Emacs Plus links native-comp output through Homebrew GCC.
                for emutls in /opt/homebrew/opt/gcc/lib/gcc/current/gcc/*/*/libemutls_w.a; do
                  if [ -f "$emutls" ]; then
                    export LIBRARY_PATH="$(dirname "$emutls")''${LIBRARY_PATH:+:$LIBRARY_PATH}"
                    break
                  fi
                done
                export DOOMPROFILELOADFILE="${emacsPkg.doomEmacs.doomProfile}/loader/init"
                export DOOMPROFILE="nix"
                export DOOMDIR="${emacsPkg.doomEmacs.doomProfile}/doomdir"
                export DOOMLOCALDIR="${config.programs.doom-emacs.doomLocalDir}"
                exec ${config.home.homeDirectory}/Applications/Emacs.app/Contents/MacOS/Emacs --init-directory="${emacsPkg.doomEmacs.doomSource}" "$@"
                EOF
                cat >$out/bin/emacsclient <<'EOF'
                #!${pkgs.runtimeShell}
                unset EMACSLOADPATH
                exec ${config.home.homeDirectory}/Applications/Emacs.app/Contents/MacOS/bin/emacsclient "$@"
                EOF
                chmod +x $out/bin/emacs $out/bin/emacsclient
                mkdir -p "$out/Applications/Doom Emacs.app/Contents/"{MacOS,Resources}
                cp ${doomIcon} "$out/Applications/Doom Emacs.app/Contents/Resources/DoomEmacs.icns"
                cat >"$out/Applications/Doom Emacs.app/Contents/Info.plist" <<'EOF'
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                  <key>CFBundleExecutable</key><string>Doom Emacs</string>
                  <key>CFBundleIdentifier</key><string>org.worldofgeese.doom-emacs</string>
                  <key>CFBundleName</key><string>Doom Emacs</string>
                  <key>CFBundleIconFile</key><string>DoomEmacs</string>
                  <key>CFBundlePackageType</key><string>APPL</string>
                  <key>CFBundleVersion</key><string>1</string>
                </dict>
                </plist>
                EOF
                ln -s ../../../../bin/emacs "$out/Applications/Doom Emacs.app/Contents/MacOS/Doom Emacs"
              ''
              else ''
                makeBinaryWrapper "${emacsPkg}/bin/emacs" "$out/bin/emacs" \
                  --unset EMACSLOADPATH \
                  --set FONTCONFIG_FILE "${emacsFontconfig}"
                makeBinaryWrapper "${emacsPkg}/bin/emacsclient" "$out/bin/emacsclient" \
                  --unset EMACSLOADPATH \
                  --set FONTCONFIG_FILE "${emacsFontconfig}"
              ''
            }
            for f in ${emacsPkg}/share/*; do
              ln -s "$f" "$out/share/$(basename "$f")"
            done
          '')
      ];
    };
  };
}
