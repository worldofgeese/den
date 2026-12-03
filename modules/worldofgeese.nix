{
  den,
  inputs,
  ...
}: {
  den.aspects.worldofgeese = {
    homeManager = {
      pkgs,
      lib,
      ...
    }: {
      imports = [inputs.helium.homeModules.default];
      home.username = "worldofgeese";
      home.homeDirectory = "/home/worldofgeese";
      home.enableNixpkgsReleaseCheck = false;

      home.packages = [
        pkgs.nerd-fonts.fira-code
      ];

      # pi's default compression chain (modules/pi.nix): rtk ships as an
      # extension in chain.json, and billion-context is the only package.
      # context-mode, caveman and headroom are opt-in per machine at runtime
      # with `pi-chain enable <name>`, so they are not declared here.
      #
      # Declared in this aspect, not in shared-devtools.nix, because that
      # aspect also configures M-02877 (darwin).
      piAgent.packages = ["npm:billion-context"];

      programs.home-manager.enable = true;
      programs.helium = {
        enable = true;
        # Upstream uses --set FONTCONFIG_FILE, which overrides system fonts.
        # Upstream also passes a shell expansion string to makeCWrapper, which
        # forwards that literal string as argv[1]. Replace both, and set the
        # Intel iHD VA-API defaults for mahakala's UHD 620 GPU.
        package = (pkgs.callPackage "${inputs.helium}/helium.nix" {}).overrideAttrs (old: {
          preFixup =
            builtins.replaceStrings
            [
              "--set FONTCONFIG_FILE"
              ''--add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto}}"''
            ]
            [
              "--set-default LIBVA_DRIVER_NAME iHD\n      --set-default LIBVA_DRIVERS_PATH /run/opengl-driver/lib/dri\n      --set-default FONTCONFIG_FILE"
              ''--add-flags "--ozone-platform-hint=auto"''
            ]
            old.preFixup;
        });
        # Move 2D rasterization and video decode to the Intel UHD 620 GPU, use
        # zero-copy DMA-BUF buffers on Wayland, and share same-site renderers
        # to reduce RAM use on mahakala.
        flags = [
          "--ignore-gpu-blocklist"
          "--enable-gpu-rasterization"
          "--enable-zero-copy"
          "--enable-native-gpu-memory-buffers"
          "--enable-gpu-memory-buffer-video-frames"
          "--enable-smooth-scrolling"
          "--enable-features=AcceleratedVideoDecodeLinuxGL,AcceleratedVideoDecodeLinuxZeroCopyGL,AcceleratedVideoEncoder,ProcessPerSiteUpToMainFrameThreshold"
        ];
      };
      fonts.fontconfig.enable = true;

      # Expose Guix system and Guix Home font directories to fontconfig so
      # GTK/GNOME apps don't render tofu for fonts only available via Guix.
      xdg.configFile."fontconfig/conf.d/90-guix-fonts.conf".text = ''
        <?xml version='1.0'?>
        <!DOCTYPE fontconfig SYSTEM 'urn:fontconfig:fonts.dtd'>
        <fontconfig>
          <dir>/run/current-system/profile/share/fonts</dir>
          <dir prefix="relative">.guix-home/profile/share/fonts</dir>
        </fontconfig>
      '';

      # Same staleness hazard as the Guix Home side (guix/home-configuration.scm,
      # 'fontconfig-cache-reset): Nix store directories also carry mtime
      # 1970-01-01, so fontconfig's mtime-keyed caches never notice a profile
      # swap and keep naming font files that were deleted.  Measured 2026-11-24:
      # fc-match sans-serif answered a NotoSans[wdth,wght].ttf that did not
      # exist, and every Chromium window rendered zero glyphs while shapes and
      # images painted normally.  fc-cache -f rescans regardless of mtime.
      home.activation.fontconfigCacheReset = lib.hm.dag.entryAfter ["writeBoundary"] ''
        if [ -e "$HOME/.config/fontconfig/fonts.conf" ]; then
          FONTCONFIG_FILE="$HOME/.config/fontconfig/fonts.conf" \
            ${pkgs.fontconfig}/bin/fc-cache -f
        fi
      '';

      # Zen Browser runs inside a Flatpak sandbox that does not mount /nix/store,
      # so a home.file symlink would be broken. Copy user.js as a regular file
      # when the Zen profile exists. All prefs are verified against Gecko 160.
      home.activation.installZenUserJs = let
        zenUserJs = pkgs.writeText "zen-user.js" ''
          // Zen performance tuning for mahakala (i7-8565U, UHD 620, 15 GiB RAM, Wayland Flatpak).
          // Managed by modules/worldofgeese.nix (home.activation.installZenUserJs).

          // Memory and tab unloading
          user_pref("zen.tab-unloader.enabled", true);
          user_pref("zen.tab-unloader.timeout-minutes", 10);
          user_pref("browser.tabs.unloadOnLowMemory", true);
          user_pref("browser.low_commit_space_threshold_percent", 20);
          user_pref("browser.low_commit_space_threshold_mb", 1536);
          user_pref("browser.sessionstore.restore_on_demand", true);
          user_pref("browser.sessionstore.restore_pinned_tabs_on_demand", true);
          user_pref("browser.sessionstore.interval", 60000);
          user_pref("browser.sessionstore.max_tabs_undo", 10);
          user_pref("browser.sessionhistory.max_total_viewers", 2);
          user_pref("dom.ipc.processPrelaunch.fission.number", 1);

          // GPU WebRender, 2D canvas, DMA-BUF, and Intel iHD VA-API
          // Disable software AV1 so sites serve VP9/H.264 for UHD 620 hardware decode.
          user_pref("gfx.webrender.all", true);
          user_pref("gfx.webrender.precache-shaders", true);
          user_pref("gfx.canvas.accelerated", true);
          user_pref("gfx.canvas.accelerated.cache-items", 4096);
          user_pref("gfx.canvas.accelerated.cache-size", 256);
          user_pref("widget.dmabuf.force-enabled", true);
          user_pref("media.ffmpeg.vaapi.enabled", true);
          user_pref("media.rdd-ffmpeg.enabled", true);
          user_pref("media.hardware-video-decoding.enabled", true);
          user_pref("media.hardware-video-decoding.force-enabled", true);
          user_pref("media.av1.enabled", false);
          user_pref("image.mem.decode_bytes_at_a_time", 65536);

          // Network
          user_pref("network.http.max-persistent-connections-per-server", 10);
          user_pref("network.dnsCacheEntries", 1000);
          user_pref("network.dnsCacheExpiration", 3600);

          // Telemetry and background reporting off
          user_pref("datareporting.healthreport.uploadEnabled", false);
          user_pref("datareporting.policy.dataSubmissionEnabled", false);
          user_pref("toolkit.telemetry.enabled", false);
          user_pref("toolkit.telemetry.unified", false);
          user_pref("toolkit.telemetry.archive.enabled", false);
          user_pref("app.shield.optoutstudies.enabled", false);
          user_pref("app.normandy.enabled", false);
          user_pref("browser.ping-centre.telemetry", false);
          user_pref("browser.newtabpage.activity-stream.feeds.telemetry", false);
          user_pref("browser.newtabpage.activity-stream.telemetry", false);
          user_pref("breakpad.reportURL", "");
          user_pref("browser.tabs.crashReporting.sendReport", false);
        '';
      in
        lib.hm.dag.entryAfter ["writeBoundary"] ''
          zen_profile="$HOME/.var/app/app.zen_browser.zen/.zen/wxy609bt.Default (release)"
          if [ -d "$zen_profile" ]; then
            install -m 644 ${zenUserJs} "$zen_profile/user.js"
          fi
        '';

      targets.genericLinux.enable = true;
      targets.genericLinux.gpu.enable = true;
      xdg.mime.enable = true;

      # Identity-specific git config (common settings from git-common aspect)
      programs.git = {
        signing = {
          signByDefault = true;
          key = "63D28F81460A224A";
          format = "openpgp";
        };
        settings = {
          user.email = "59834693+worldofgeese@users.noreply.github.com";
          user.name = "worldofgeese";
        };
      };

      programs.starship = {
        enable = true;
        settings = {
          kubernetes = {disabled = true;};
          nodejs = {disabled = true;};

          # The first terminal of a session was printing
          #   [WARN] (starship::context): Scanning current directory timed out
          # and then rendering a prompt with no language/VCS segments.
          #
          # It is a cold-cache effect, not a slow machine, which is why only the
          # FIRST terminal showed it: omarchy-cmd-terminal-cwd has no previous
          # terminal to inherit a directory from, so it falls back to $HOME --
          # 153 entries here, five of them store symlinks -- and starship's
          # default scan_timeout is 30ms. Measured warm, the same scan takes
          # 17ms, so the default sits just under a cold stat of that directory
          # and just over a warm one.
          #
          # 100ms rather than something larger: it has to exceed a cold scan of
          # a home directory, not mask a genuinely pathological one. A prompt
          # that blocks for longer than this is worth being told about.
          scan_timeout = 100;
        };
      };

      # direnv, eza, bat, zoxide, jq, atuin, now come from shared-devtools
      # (included via workstation → shared-devtools)

      programs.atuin.settings = {
        sync_address = "https://api.atuin.sh";
      };

      programs.password-store = {
        enable = true;
        settings = {
          PASSWORD_STORE_DIR = "$XDG_DATA_HOME/password-store";
        };
      };

      programs.broot = {
        enable = true;
        settings.modal = true;
      };

      programs.navi.enable = true;
      programs.pet.enable = true;

      # Helium's upstream .desktop uses absolute Nix store paths for Exec and
      # Icon, which GNOME on Guix System can't resolve. Override with PATH-
      # relative command. Icon placed in local hicolor so GNOME can find it.
      home.file.".local/share/icons/hicolor/256x256/apps/helium.png".source = "${pkgs.callPackage "${inputs.helium}/helium.nix" {}}/share/icons/hicolor/256x256/apps/helium.png";

      xdg.desktopEntries.helium = {
        name = "Helium";
        genericName = "Web Browser";
        comment = "Access the Internet";
        exec = "helium %U";
        terminal = false;
        icon = "helium";
        categories = ["Network" "WebBrowser"];
        mimeType = [
          "text/html"
          "application/xhtml+xml"
          "x-scheme-handler/http"
          "x-scheme-handler/https"
        ];
        startupNotify = true;
        settings = {
          StartupWMClass = "helium";
        };
        actions = {
          new-window = {
            name = "New Window";
            exec = "helium";
          };
          new-private-window = {
            name = "New Incognito Window";
            exec = "helium --incognito";
          };
        };
      };

      dconf.settings = {
        "org/gnome/shell" = {
          enabled-extensions = [
            "appindicatorsupport@rgcjonas.gmail.com"
            "all-in-one-clipboard@NiffirgkcaJ.github.com"
          ];
        };
        "org/gnome/Console" = {
          use-system-font = false;
          custom-font = "JetBrains Mono 11";
        };
        # Turn off the GNOME LocalSearch (Tracker3) file indexer.
        # D-Bus starts localsearch-3 on demand. On 2026-11-30 we measured that
        # it read 14 GB to index $HOME, which holds a 163 GB phone backup.
        # After ~/.cache/tracker3 was deleted, its extractor crash-looped
        # once per second for 28 h into ~/.local/state/shepherd/dbus.log.
        "org/freedesktop/tracker3/miner/files" = {
          crawling-interval = -2; # never crawl
          enable-monitors = false; # no inotify watches
          index-recursive-directories = lib.hm.gvariant.mkEmptyArray lib.hm.gvariant.type.string;
          index-single-directories = lib.hm.gvariant.mkEmptyArray lib.hm.gvariant.type.string;
          index-removable-devices = false;
          index-optical-discs = false;
        };
      };
    };
  };
}
