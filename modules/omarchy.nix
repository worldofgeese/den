#
# Omarchy (via nixarchy) on Guix System.
#
# Only the HOME MANAGER half of nixarchy is imported. nixosModules.nixarchy is
# unusable here: it sets services.displayManager.sessionPackages,
# security.pam.services, security.polkit, boot.plymouth, programs.hyprland,
# xdg.portal, users.users and fonts.packages -- none of which exist outside
# NixOS. The two pieces of it that actually matter are ported into
# guix/system.scm: the GDM session entry (omarchy-desktop-session) and the
# lock-screen PAM stack (omarchy-lock-password).
#
# With osConfig == null the module runs in what nixarchy calls Mode A: no app
# selection, no Install-menu rewrites, no session entry -- and, importantly, it
# adds cfg.package.passthru.runtimeDeps (69 packages) to home.packages, which is
# how Hyprland, Quickshell, hyprlock, foot, libnotify, glib and
# xdg-terminal-exec arrive without being named here. Do NOT re-list any of
# those: home.packages holding two builds of one program is a buildEnv conflict,
# and the module's own comment records that failure surfacing as "two given
# paths contain a conflicting subpath".
#
# WHY QUICKSHELL COMES FROM NIX AND NOT GUIX
#
# Guix does package quickshell, at 0.3.0. Nixarchy enforces a >= 0.3.1 FLOOR
# (flake.nix) because 0.3.0's session lock reaches qFatal when screens sleep and
# wake while locked, and the Wayland session-lock protocol deliberately keeps
# the compositor locked when its lock client disappears -- leaving a blank
# screen with nowhere to type a password and power-cycling as the only way back
# in. Upstream records that happening three times in one night on a real
# machine. So this is a correctness constraint, not a preference.
#
# Guix's hyprland (0.55.4) would probably work, since Omarchy 4.x needs >= 0.55,
# but nixarchy pins 0.56.2 from the Hyprland flake and that is the pair the Lua
# config is tested against. A Lua API mismatch fails at session start, not at
# build time, so the tested pair is worth the closure until there is a reason to
# change it.
#
# THE SYSTEMD PROBLEM
#
# Omarchy assumes a systemd user manager. pid1 here is shepherd. Of the 460
# scripts the coupling was inventoried as: systemctl 33, uwsm 34, journalctl 5,
# systemd-inhibit 3, busctl 5. Most degrade harmlessly, and that was checked
# rather than hoped:
#
#   - omarchy-restart-shell already writes `systemctl --user show-environment
#     2>/dev/null` and falls back to $OMARCHY_PATH.
#   - autostart.lua's two systemd lines are fire-and-forget hl.exec_cmd, and
#     `dbus-update-activation-environment --systemd --all` exits 0 on this
#     machine even with no systemd (verified).
#   - uwsm-app's 30 call sites all funnel through default/hypr/helpers.lua, and
#     `uwsm` itself IS in runtimeDeps, so the binary exists; what is lost is
#     app.slice per-app resource isolation, which has no shepherd equivalent.
#
# Exactly one is fatal and it is on the startup path: omarchy-launch-shell pipes
# Quickshell through `systemd-cat`, which here fails with "Failed to create
# stream fd: No such file or directory" and exit 1 -- so the bar would never
# start. It is replaced below.
{
  den,
  inputs,
  ...
}: let
  chromiumPerf = import ./_chromium-perf.nix;
in {
  den.aspects.omarchy = {
    homeManager = {
      pkgs,
      config,
      lib,
      ...
    }: let
      # The Superwhisper release carries its own launcher and binary set. Both
      # the CLI and the settings window dlopen libwayland-client, and the
      # release RUNPATH holds no wayland store path, so the settings window
      # aborted with "The wayland library could not be loaded" (measured
      # 2026-11-27). Vulkan is dlopened the same way. Both library directories
      # are appended to LD_LIBRARY_PATH for every entry point, so the CLI, the
      # indicator, the workers and the settings window all get them.
      #
      # VK_ICD_FILENAMES stays unset. The Vulkan loader reads the Guix mesa
      # ICDs through $XDG_DATA_DIRS on this deploy target, and the settings
      # window opens with no ICD override (measured 2026-11-27).
      #
      # SUPERWHISPER_RUNTIME is exported before the app's own launcher runs,
      # because the app falls back to `systemctl --user` when the variable is
      # unset, and Guix System has no systemd user manager. A caller's value
      # wins, so a test or a second profile can still redirect the socket.
      #
      # SUPERWHISPER_APP_DIR is the other half: the settings window runs
      # `assets/omarchy-plugin/superwhisper-panel/status.py` through python3 to
      # read the daemon, and it looks for that script under this variable
      # first. Without it the window falls back to the build-time path
      # /src/app/assets/... and shows "Could not read Superwhisper status"
      # (measured with strace 2026-11-27). The app's own launcher sets this
      # variable for the CLI, so only the directly launched binaries need it.
      nixarchyPkgs = (pkgs.extend inputs.nixarchy.overlays.default).extend (_final: prev: let
        superwhisper = prev.nixarchy-apps.superwhisper.overrideAttrs (old: {
          nativeBuildInputs = (old.nativeBuildInputs or []) ++ [prev.makeWrapper];
          postFixup =
            (old.postFixup or "")
            + ''
              wrapSuperwhisper() {
                wrapProgram "$1" \
                  --suffix LD_LIBRARY_PATH : ${prev.lib.makeLibraryPath [prev.wayland prev.vulkan-loader]} \
                  --set-default SUPERWHISPER_APP_DIR "$out/share/superwhisper/app" \
                  --run 'export SUPERWHISPER_RUNTIME="''${SUPERWHISPER_RUNTIME:-''${XDG_RUNTIME_DIR:?}/superwhisper}"'
              }
              for program in "$out"/share/superwhisper/app/bin/*; do
                wrapSuperwhisper "$program"
              done
              wrapSuperwhisper "$out/bin/superwhisper"
            '';
        });
        chatgpt = chromiumPerf.wrapApp {
          pkgs = prev;
          pkg = prev.chatgpt;
        };
      in {
        inherit chatgpt;
        nixarchy-apps = prev.nixarchy-apps // {inherit superwhisper;};
      });
      omarchy = nixarchyPkgs.omarchy;

      # Guix replacements for Omarchy's package, update, DNS, channel and
      # reminder flows (scripts/omarchy-guix/). @name@ placeholders are filled
      # here; @table@ is filled in postInstall, where the table's path exists.
      # Superwhisper helpers are generated below because their app and service
      # paths are Nix store references.
      guixScript = name: file: vars:
        pkgs.writeShellScript name (builtins.replaceStrings
          (map (v: "@${v}@") (builtins.attrNames vars))
          (builtins.attrValues vars)
          (builtins.readFile (../scripts/omarchy-guix + "/${file}")));

      # Omarchy app id -> nixpkgs attribute, from nixarchy's own app table.
      # Apps that are a NixOS module (`option`) map to their package when the
      # module is just programs.<package>; the rest need NixOS and stay out.
      appMap = pkgs.writeText "omarchy-app-attrs.tsv" (lib.concatStrings (lib.mapAttrsToList
        (id: app: let
          option = app.option or [];
          attr =
            if (app.attr or null) != null
            then app.attr
            else if lib.length option == 2 && lib.head option == "programs"
            then lib.last option
            else null;
        in
          lib.optionalString (attr != null) "${id}\t${attr}\n")
        (import "${inputs.nixarchy}/data/apps.nix")));

      denAppsSource = guixScript "omarchy-den-apps-source" "den-apps.sh" {};
      denApps = pkgs.writeShellScript "omarchy-den-apps" ''
        set -euo pipefail
        if [[ -z ''${DEN_DIR:-} ]]; then
          den_source=''${XDG_STATE_HOME:-$HOME/.local/state}/den/app-source
          # -e follows the symlink, so a marker whose workspace was removed
          # falls back to the main checkout instead of failing every
          # app-list command.
          if [[ ! -e $den_source ]]; then
            den_source=$HOME/.config/home-manager
          fi
          DEN_DIR=$den_source
        fi
        export DEN_DIR
        app_state=''${XDG_STATE_HOME:-$HOME/.local/state}/den
        app_lock=$app_state/app-list.lock
        if [[ ''${DEN_APPS_SETUP_LOCKED:-0} == 1 && /proc/self/fd/8 -ef $app_lock ]]; then
          exec 8>&-
          exec ${denAppsSource} "$@"
        fi
        umask 077
        mkdir -p "$app_state"
        status=0
        ${pkgs.util-linux}/bin/flock --nonblock --conflict-exit-code 75 --close "$app_lock" ${denAppsSource} "$@" || status=$?
        if ((status == 75)); then
          echo 'The app list is busy. Wait for the current app operation to finish and try again.' >&2
        fi
        exit "$status"
      '';
      superwhisperService = pkgs.writeShellScript "omarchy-superwhisper-service" ''
        set -euo pipefail

        case ''${1:-} in start|stop|stop-owned) ;; *) echo 'Usage: superwhisper-service {start|stop|stop-owned}' >&2; exit 2 ;; esac
        umask 077
        runtime=''${SUPERWHISPER_RUNTIME:-''${XDG_RUNTIME_DIR:?}/superwhisper}
        mkdir -p "$runtime"
        exec 9>"$runtime/omarchy-control.lock"
        ${pkgs.util-linux}/bin/flock -w 10 9
        lock=$runtime/omarchy-daemon.lock
        owner=$runtime/omarchy-daemon.owner
        owner_token=''${SUPERWHISPER_OWNER_TOKEN:-}
        running() { [[ -S $runtime/control.sock ]] && superwhisper status >/dev/null 2>&1; }

        if [[ $1 == stop-owned ]]; then
          [[ -n $owner_token ]] || { echo 'stop-owned requires an owner token.' >&2; exit 2; }
          [[ -f $owner && $(<"$owner") == "$owner_token" ]] || exit 0
        fi

        if [[ $1 == stop || $1 == stop-owned ]]; then
          if ${pkgs.util-linux}/bin/flock --nonblock "$lock" true; then
            rm -f "$owner"
            if [[ $1 == stop ]] && command -v superwhisper >/dev/null && running; then
              echo 'Superwhisper started outside this setup. Close it before removal.' >&2
              exit 1
            fi
            exit 0
          fi
          ${pkgs.psmisc}/bin/fuser --kill -TERM "$lock" >/dev/null 2>&1 || true
          for ((attempt=0; attempt<100; attempt++)); do
            if ${pkgs.util-linux}/bin/flock --nonblock "$lock" true; then
              rm -f "$owner"
              exit 0
            fi
            sleep .1
          done
          echo 'Superwhisper did not stop. The package selection stays unchanged.' >&2
          exit 1
        fi

        command -v superwhisper >/dev/null
        if running; then exit 0; fi
        state=''${XDG_STATE_HOME:-$HOME/.local/state}/superwhisper
        mkdir -p "$state"
        log=$state/guix-daemon.log
        if [[ -n $owner_token ]]; then
          [[ $owner_token =~ ^[A-Za-z0-9_-]+$ ]] || { echo 'Invalid Superwhisper owner token.' >&2; exit 2; }
        fi
        # The child Bash expands its own positional parameters.
        # shellcheck disable=SC2016
        ${pkgs.util-linux}/bin/setsid --fork ${pkgs.util-linux}/bin/flock --no-fork --nonblock "$lock" \
          ${pkgs.bash}/bin/bash -euo pipefail -c '
            owner=$1
            owner_token=$2
            shift 2
            if [[ -n $owner_token ]]; then
              owner_tmp=$(mktemp "$owner.XXXXXX")
              printf "%s\n" "$owner_token" >"$owner_tmp"
              mv -f -- "$owner_tmp" "$owner"
            else
              rm -f -- "$owner"
            fi
            exec "$@"
          ' _ "$owner" "$owner_token" superwhisper daemon \
          9>&- </dev/null >>"$log" 2>&1
        for ((attempt=0; attempt<100; attempt++)); do
          if running; then exit 0; fi
          sleep .1
        done
        echo "Superwhisper did not become ready. Read $log." >&2
        exit 1
      '';
      superwhisperAutostart = pkgs.writeShellScript "omarchy-superwhisper-autostart" ''
        set -euo pipefail

        selection=''${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/defaults/dictation
        if [[ -f $selection ]] && [[ $(<"$selection") == superwhisper ]]; then
          ${superwhisperService} start
        fi
      '';
      superwhisperInstall = pkgs.writeShellScript "omarchy-install-dictation-superwhisper" ''
        set -euo pipefail

        background=false
        if [[ ''${1:-} == --background ]]; then background=true; shift; fi
        if (($#)); then
          echo 'Usage: omarchy install dictation superwhisper [--background]' >&2
          exit 1
        fi

        cat <<'NOTICE'
        Superwhisper is proprietary software. Cloud sends audio, transcripts and any
        needed prompt or context for processing; Offline runs models on this device.
        Superwhisper says its own Cloud models process audio and transcripts in memory
        and do not retain them after a request. Third-party Cloud models follow their
        providers' terms and retention practices.
        The app can contact the vendor on startup even before a recording. Crash reports
        will be turned off before startup. Read the vendor's terms and privacy policy:
        https://superwhisper.com/terms
        https://superwhisper.com/privacy
        NOTICE
        mode=$(gum choose 'Cloud' 'Offline') || exit 0
        case $mode in Cloud|Offline) ;; *) exit 1 ;; esac
        gum confirm "Install Superwhisper and use $mode?" || exit 0

        umask 077
        app_state=''${XDG_STATE_HOME:-$HOME/.local/state}/den
        mkdir -p "$app_state"
        exec 8>>"$app_state/app-list.lock"
        if ! ${pkgs.util-linux}/bin/flock --nonblock 8; then
          echo 'Another Superwhisper setup or removal is already running. Wait for it to finish before trying again.' >&2
          exit 1
        fi

        preferences=''${XDG_CONFIG_HOME:-$HOME/.config}/superwhisper/preferences.json
        selection=''${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/defaults/dictation
        tmp=
        selection_backup=
        selection_had_previous=false
        selection_change_attempted=false
        setup_complete=false
        app_added=false
        daemon_start_attempted=false
        crash_reports_disabled=false
        owner_token="setup-$BASHPID-$RANDOM-$RANDOM"

        cleanup_setup() {
          status=$?
          trap - EXIT
          [[ -z $tmp ]] || rm -f "$tmp"
          cleanup_failed=false
          if ((status != 0)) && [[ $setup_complete == false ]]; then
            if [[ $daemon_start_attempted == true ]]; then
              if ! SUPERWHISPER_OWNER_TOKEN=$owner_token ${superwhisperService} stop-owned 8>&-; then
                cleanup_failed=true
              fi
            fi
            if [[ $app_added == true && $cleanup_failed == false ]]; then
              if ! DEN_APPS_SETUP_LOCKED=1 ${denApps} remove nixarchy-apps.superwhisper; then cleanup_failed=true; fi
            fi
            if [[ $selection_change_attempted == true ]]; then
              if [[ -f $selection && $(<"$selection") == superwhisper ]]; then
                if [[ $selection_had_previous == true ]]; then
                  mv -f -- "$selection_backup" "$selection" || cleanup_failed=true
                else
                  rm -f -- "$selection" || cleanup_failed=true
                fi
              fi
            fi
            if [[ $cleanup_failed == true ]]; then
              echo 'Superwhisper setup failed. Automatic cleanup was incomplete. Check the app list and use the removal menu if needed.' >&2
              if [[ -n $selection_backup && ( -e $selection_backup || -L $selection_backup ) ]]; then
                echo "The previous dictation choice is saved at $selection_backup." >&2
              fi
            else
              echo 'Superwhisper setup failed. This attempt cleaned up its app and daemon changes. Any app or daemon that existed before setup remains unchanged. The previous dictation choice was restored if it was still selected; a newer choice was preserved.' >&2
              if [[ $crash_reports_disabled == true ]]; then
                echo 'Crash reports remain disabled.' >&2
              else
                echo "The crash-report preference was not updated; any previous value remains unchanged in $preferences." >&2
              fi
            fi
          fi
          if [[ -n $selection_backup && ( -e $selection_backup || -L $selection_backup ) ]]; then
            if [[ $setup_complete == true || $cleanup_failed == false ]]; then
              rm -f -- "$selection_backup"
            fi
          fi
          exit "$status"
        }
        trap cleanup_setup EXIT

        mkdir -p "''${preferences%/*}"
        tmp=$(mktemp "$preferences.XXXXXX")
        if [[ -f $preferences ]]; then
          jq '.errorLoggingEnabled = false' "$preferences" >"$tmp"
        else
          jq -n '{errorLoggingEnabled: false}' >"$tmp"
        fi
        mv "$tmp" "$preferences"
        crash_reports_disabled=true

        existing_apps=$(DEN_APPS_SETUP_LOCKED=1 ${denApps} list)
        case $'\n'"$existing_apps"$'\n' in
          *$'\nnixarchy-apps.superwhisper\n'*) ;;
          *) app_added=true ;;
        esac
        DEN_APPS_SETUP_LOCKED=1 ${denApps} add nixarchy-apps.superwhisper
        daemon_start_attempted=true
        SUPERWHISPER_OWNER_TOKEN=$owner_token ${superwhisperService} start 8>&-
        superwhisper models select "''${mode,,}" >/dev/null 8>&-
        superwhisper shortcuts set toggle Ctrl+Alt+Space >/dev/null 8>&-
        superwhisper shortcuts set hold none >/dev/null 8>&-
        mkdir -p "''${selection%/*}"
        selection_backup=$(mktemp "$selection.XXXXXX")
        rm -f -- "$selection_backup"
        if [[ -e $selection || -L $selection ]]; then
          cp -a -- "$selection" "$selection_backup"
          selection_had_previous=true
        fi
        selection_change_attempted=true
        omarchy-dictation-use superwhisper 8>&-
        omarchy-restart-hyprctl 8>&-
        setup_complete=true
        exec 8>&-
        if [[ $background == false ]]; then
          omarchy-notification-send -g  "$(omarchy-i18n dictation.superwhisperReady)" "$(omarchy-i18n dictation.hint)" -t 10000 \
            || echo 'Superwhisper is ready, but the notification could not be sent.' >&2
          superwhisper settings || echo 'Superwhisper is ready, but its settings window could not be opened.' >&2
        fi
      '';
      superwhisperRemove = pkgs.writeShellScript "omarchy-remove-dictation-superwhisper" ''
        set -euo pipefail

        umask 077
        app_state=''${XDG_STATE_HOME:-$HOME/.local/state}/den
        mkdir -p "$app_state"
        exec 8>>"$app_state/app-list.lock"
        if ! ${pkgs.util-linux}/bin/flock --nonblock 8; then
          echo 'A Superwhisper setup or removal is already running. Wait for it to finish before trying again.' >&2
          exit 1
        fi

        ${superwhisperService} stop 8>&-
        DEN_APPS_SETUP_LOCKED=1 ${denApps} remove nixarchy-apps.superwhisper

        selection=''${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/defaults/dictation
        if [[ -f $selection && $(<"$selection") == superwhisper ]]; then
          rm "$selection"
        fi
        omarchy-restart-hyprctl 8>&-
      '';
      superwhisperDictation = pkgs.writeShellScript "omarchy-dictation-superwhisper" ''
        set -euo pipefail

        case ''${1:-} in
          start|toggle)
            ${superwhisperService} start
            if [[ $1 == start ]]; then superwhisper start
            else superwhisper record; fi
            ;;
          stop)
            runtime=''${SUPERWHISPER_RUNTIME:-''${XDG_RUNTIME_DIR:?}/superwhisper}
            if command -v superwhisper >/dev/null && [[ -S $runtime/control.sock ]]; then
              superwhisper stop
            fi
            ;;
          *) echo 'Usage: omarchy dictation superwhisper <start|stop|toggle>' >&2; exit 1 ;;
        esac
      '';
      guixPkgScripts = {
        omarchy-pkg-add = "pkg-add.sh";
        omarchy-pkg-drop = "pkg-drop.sh";
        omarchy-pkg-remove = "pkg-remove.sh";
        omarchy-pkg-install = "pkg-install.sh";
        omarchy-pkg-aur-install = "pkg-install.sh";
        omarchy-update = "update.sh";
        omarchy-channel-set = "channel-set.sh";
        omarchy-refresh-plymouth = "refresh-plymouth.sh";
        omarchy-dns = "dns.sh";
      };
      # A named function, not an inline lambda: Alejandra 4.1.0 and 5.0.0
      # indent an inline lambda argument differently, so no layout passed both
      # (the 2026-12-23 flake bump, #254, failed ci/fmt on it).
      guixPkgScriptDrv = name: file:
        guixScript name file {
          appmap = "${appMap}";
          denApps = "${denApps}";
          table = "@table@";
        };
      guixPkgScriptDrvs =
        lib.mapAttrs guixPkgScriptDrv guixPkgScripts
        // {
          omarchy-install-dictation-superwhisper = superwhisperInstall;
          omarchy-remove-dictation-superwhisper = superwhisperRemove;
          omarchy-dictation-superwhisper = superwhisperDictation;
        };
      setTimezone = guixScript "omarchy-guix-set-timezone" "set-timezone.sh" {};
      reminderRun = guixScript "omarchy-guix-reminder-run" "reminder-run.sh" {
        setsid = "${pkgs.util-linux}/bin/setsid";
      };
      # The Guix logo from the artwork commit Guix's own guix-icons package
      # uses, rasterised because this quickshell has no SVG image plugin.
      guixMenuIcon = pkgs.runCommand "guix-menu-icon.png" {
        nativeBuildInputs = [pkgs.librsvg];
        src = pkgs.fetchurl {
          url = "https://codeberg.org/guix/artwork/raw/commit/08259679a0faef63e3ba169df5b937d836bd9262/logo/Guix.svg";
          hash = "sha256-f9guYkqZR6aho/NesU2GUVX9i4s7GSSj/biLjo6GaP8=";
        };
      } ''rsvg-convert --keep-aspect-ratio --height 256 "$src" -o "$out"'';
      guixPolkit = (pkgs.polkit.override {useSystemd = false;}).overrideAttrs (old: {
        postPatch =
          old.postPatch
          + ''
            substituteInPlace src/polkitagent/polkitagentsession.c \
              --replace-fail '/run/wrappers/bin/' '/run/privileged/bin/'
          '';
      });
      guixQuickshell = omarchy.passthru.quickshell.override {polkit = guixPolkit;};
      sessionSyncGuard = pkgs.writeShellScript "omarchy-session-sync-guard" (
        builtins.readFile ../scripts/omarchy-guix/session-sync-guard.sh
      );
      sessionSyncCheck = "[[ -n $selected_instance ]] || fail 'the shell has no Hyprland instance; nothing was changed'";
      inputMethodPython = pkgs.python3.withPackages (ps: [ps.pygobject3]);
      inputMethodIndicator = pkgs.writeShellScript "omarchy-input-method-indicator" ''
        export GI_TYPELIB_PATH="${lib.getLib pkgs.glib}/lib/girepository-1.0''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
        exec ${inputMethodPython}/bin/python3 "$@"
      '';
      # omarchy-launch-shell without systemd-cat.
      #
      # Upstream's version exists to keep Quickshell's log out of the tmpfs
      # instance dir, so the idle/lock trail survives a reboot. That reasoning
      # holds here; only the journal does not exist, so the log goes to a file
      # under $XDG_STATE_HOME.
      #
      # The rest of upstream's structure is preserved deliberately: the shell is
      # backgrounded (bash defers a trap until a foreground command returns but
      # interrupts `wait`), the loop distinguishes an interrupted wait from a
      # dead child, and the file watcher stays off so a package upgrade
      # rewriting $OMARCHY_PATH/shell cannot reload against a half-written tree.
      #
      # The `# omarchy:` metadata lines are kept verbatim: bin/omarchy discovers
      # subcommands by grepping siblings for exactly those, so dropping them
      # removes the command from the CLI without an error.
      # Whether the lock screen must lock as the shell starts: once per boot,
      # after an unattended agent-unlock boot (guix/agent-unlock.sh). Exit 0
      # means lock. Inert without /etc/agent-unlock, and fail-closed with it:
      # anything but a recorded `interactive` boot locks, so a cleanup service
      # that failed or has not run yet cannot leave an unattended desktop open.
      agentBootLockCheck = pkgs.writeShellScript "omarchy-agent-boot-lock-check" ''
        [ -e /etc/agent-unlock ] || exit 1
        [ "$(cat /run/agent-unlock/boot-mode 2>/dev/null)" = interactive ] && exit 1
        boot=$(cat /proc/sys/kernel/random/boot_id)
        marker="''${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/agent-boot-locked"
        [ "$(cat "$marker" 2>/dev/null)" = "$boot" ] && exit 1
        mkdir -p "''${marker%/*}"
        printf '%s\n' "$boot" >"$marker"
      '';

      launchShell = pkgs.writeShellScript "omarchy-launch-shell" ''
        # omarchy:summary=Launch the Omarchy shell with its log kept in a file
        # omarchy:hidden=true

        log_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
        mkdir -p "$log_dir"
        log_file="$log_dir/shell.log"

        # Bounded, or a crash loop fills the disk.
        if [ -f "$log_file" ] && [ "$(stat -c %s "$log_file" 2>/dev/null || echo 0)" -gt 4194304 ]; then
          mv -f "$log_file" "$log_file.1"
        fi

        run_shell() {
          {
            echo "--- quickshell starting $(date -Is)"
            QS_DISABLE_FILE_WATCHER=1 QS_NO_RELOAD_POPUP=1 \
              ${guixQuickshell}/bin/quickshell -n -p "$OMARCHY_PATH/shell" 2>&1
            echo "--- quickshell exited $? at $(date -Is)"
          } >>"$log_file" 2>&1 &
          shell_pid=$!

          local status
          while true; do
            wait "$shell_pid"
            status=$?

            # An interrupted wait and a shell killed by that signal report alike.
            kill -0 "$shell_pid" 2>/dev/null || break
          done

          shell_pid=""
          return $status
        }

        # A compositor busy reconfiguring outputs can miss a query without
        # being gone, and that is exactly when the shell dies.
        compositor_alive() {
          local attempt
          for attempt in 1 2 3; do
            hyprctl version >/dev/null 2>&1 && return 0
            sleep 1
          done
          return 1
        }

        shell_pid=""
        terminating=0

        stop() {
          terminating=1
          [ -n "$shell_pid" ] && kill -TERM "$shell_pid" 2>/dev/null
          return 0
        }
        trap stop HUP INT TERM

        attempts=0
        window_started=$SECONDS

        # Upstream's supervision logic, kept rather than simplified. The first
        # version of this file dropped everything except compositor_alive and
        # spun: Quickshell exits 0 when another instance already holds the
        # configuration lock, printing "An instance of this configuration is
        # already running", so a loop that only stops when the compositor dies
        # relaunches it once a second forever. Measured before the fix: 2887
        # respawns, a 471K log and three competing omarchy-launch-shell
        # processes.
        #
        # So all three of upstream's exits are here:
        #   - status 0 means the shell decided to stop, including the
        #     already-running case. Not an error, and not something to retry.
        #   - the attempt budget turns a crash loop into one bounded burst and
        #     then a clear message, instead of an invisible spin.
        #   - terminating is checked on both sides of the backoff, because a
        #     signal during `sleep` is only delivered once the sleep returns.
        while true; do
          [ "$terminating" = 1 ] && exit 0

          run_shell
          status=$?

          [ "$terminating" = 1 ] && exit 0
          [ "$status" = 0 ] && exit 0

          # Relaunching into a session already tearing down burns the budget.
          compositor_alive || exit 0

          if [ $((SECONDS - window_started)) -gt 60 ]; then
            attempts=0
            window_started=$SECONDS
          fi

          attempts=$((attempts + 1))
          if [ "$attempts" -gt 5 ]; then
            echo "Giving up on the Omarchy shell after $attempts relaunches in under a minute." >>"$log_file"
            exit 1
          fi

          echo "Omarchy shell exited with status $status; relaunching." >>"$log_file"
          sleep 1
        done
      '';
      # Stands in for uwsm-app, which cannot work without a systemd user
      # manager. See the override in postInstall below for why this exists and
      # what it costs.
      #
      # `exec "$@"` and nothing else: uwsm-app's job here is only to run the
      # command, and the callers already supply setsid where they want the
      # process detached. Keeping it this thin means a caller's exit status and
      # stdio behave exactly as they would without the wrapper.
      uwsmAppShim = pkgs.writeShellScript "uwsm-app" ''
        # omarchy:hidden=true

        # Callers all use `uwsm-app -- CMD ARGS...`; drop the separator so the
        # command is argv[0]. A bare `--` with nothing after it is a no-op
        # rather than an error, matching how uwsm-app treats an empty app.
        [ "''${1-}" = "--" ] && shift
        [ $# -eq 0 ] && exit 0

        exec "$@"
      '';

      # Folio 0.7.5, from the nixarchy-folio flake input, built against this
      # flake's nixpkgs.
      folio = inputs.nixarchy-folio.packages.${pkgs.stdenv.hostPlatform.system}.folio;

      # Toggle ultra power-saving mode from the Go Mobile bar widget.
      omarchyGoMobile = pkgs.writeShellScriptBin "omarchy-go-mobile" (
        builtins.readFile ../plugins/omarchy-go-mobile/bin/omarchy-go-mobile.sh
      );
    in {
      imports = [inputs.nixarchy.homeManagerModules.nixarchy];

      programs.nixarchy = {
        enable = true;

        # The tree with omarchy-launch-shell replaced.
        #
        # Through the module's own `package` option and its default expression,
        # not a separate build: the default is
        # `(pkgs.extend nixarchy.overlays.default).omarchy`, built against THIS
        # flake's nixpkgs, and `inputs.nixarchy.packages.*.omarchy` would be a
        # second copy of ~69 dependencies built against nixarchy's nixpkgs.
        #
        # postInstall, because it runs inside the same derivation and so the
        # replacement is what every caller resolves -- the QML bar, the menu and
        # the CLI alike. A PATH shim would only cover callers that inherit the
        # session PATH, and the guard below makes a rename upstream a BUILD
        # failure rather than a script silently installed under a name nothing
        # calls. That guard is copied from nixarchy's own nix-bin loop
        # (pkgs/omarchy/default.nix:1030), which fails the same way for the same
        # reason.
        package =
          (omarchy.override {
            # Keep nixarchy's lock fixes, but use elogind to find the session.
            quickshell = guixQuickshell;
          }).overrideAttrs
          (old: {
            postInstall =
              (old.postInstall or "")
              + ''
                target=$out/share/omarchy/bin/omarchy-launch-shell
                if [ ! -e "$target" ]; then
                  echo "omarchy-launch-shell no longer exists in this Omarchy version;" >&2
                  echo "the Guix systemd-cat replacement in modules/omarchy.nix is stale." >&2
                  exit 1
                fi
                install -Dm755 ${launchShell} "$target"

                # Shepherd has no systemd user environment to update.
                substituteInPlace "$out/share/omarchy/bin/nixarchy-shell-session" \
                  --replace-fail 'dbus-update-activation-environment --systemd' \
                    'dbus-update-activation-environment' \
                  --replace-fail ${lib.escapeShellArg sessionSyncCheck} \
                    ${lib.escapeShellArg ''
                  sync_guard_status=0
                  ${sessionSyncGuard} "$selected_tree" || sync_guard_status=$?
                  if ((sync_guard_status == 2)); then exit 0; fi
                  if ((sync_guard_status != 0)); then exit "$sync_guard_status"; fi
                  ${sessionSyncCheck}
                ''}

                # nixarchy now rewrites /usr/bin/python3 here itself (a Python
                # with pygobject3, but no GI_TYPELIB_PATH), so match whichever
                # python3 is in the command and fail if none is.
                qml="$out/share/omarchy/shell/Commons/InputMethodState.qml"
                sed -i -E 's#command: \["[^"]*/python3"#command: ["${inputMethodIndicator}"#' "$qml"
                grep -qF '${inputMethodIndicator}' "$qml" || {
                  echo "InputMethodState.qml no longer runs python3; update modules/omarchy.nix" >&2
                  exit 1
                }
                substituteInPlace "$out/share/omarchy/default/omarchy/omarchy-menu.jsonc" \
                  --replace-fail '"action":"systemctl suspend"' \
                    '"action":"/run/current-system/profile/bin/loginctl suspend"' \
                  --replace-fail '"action":"systemctl hibernate"' \
                    '"action":"/run/current-system/profile/bin/loginctl hibernate"'

                # first-run's systemd step, made non-fatal.
                #
                # enable-user-units.sh runs `systemctl --user daemon-reload`
                # under `set -euo pipefail`. With no systemd user manager that
                # prints "Failed to connect to user scope bus via local
                # transport" and exits 1, which aborts the script before its
                # own unit-filtering loop -- the loop nixarchy added precisely
                # so that an ABSENT unit is not fatal.
                #
                # The cost is the same one nixarchy's own header describes for
                # the bug it fixed: omarchy-provision-first-run marks itself
                # done only when every step succeeded, so this single failure
                # means the marker is never written and first-run repeats at
                # every login -- a welcome notification on every boot, for the
                # life of the machine. Measured in first-run.log: four logins,
                # four "first-run will retry next login", with "enable user
                # systemd units" the only step still failing.
                #
                # Made non-fatal rather than removed, so the script's own
                # filtering loop stays the single decision point: with no
                # manager its six `systemctl --user cat` probes all fail, `want`
                # ends up empty and the script exits 0 on its own. On a machine
                # that does have a user manager nothing changes at all, and
                # units that exist still report their own failures.
                #
                # nixarchy now replaces the script with a bare `exit 0`
                # (pkgs/omarchy/enable-user-units.sh), which already succeeds
                # with no user manager. Skip the patch only while it calls no
                # systemctl at all; any systemctl call in another shape still
                # fails the build.
                units=$out/share/omarchy/install/user/first-run/enable-user-units.sh
                if [ ! -e "$units" ]; then
                  echo "enable-user-units.sh no longer exists in this Omarchy version;" >&2
                  echo "the Guix systemd guard in modules/omarchy.nix is stale." >&2
                  exit 1
                fi
                if grep -q 'systemctl' "$units"; then
                  if ! grep -q '^systemctl --user daemon-reload$' "$units"; then
                    echo "enable-user-units.sh no longer opens with a bare daemon-reload;" >&2
                    echo "the Guix systemd guard in modules/omarchy.nix is stale." >&2
                    exit 1
                  fi
                  substituteInPlace "$units" \
                    --replace-fail 'systemctl --user daemon-reload' \
                      'systemctl --user daemon-reload || true'
                fi

                # uwsm-app, replaced by a shim that just runs the command.
                #
                # THE MOST IMPORTANT OVERRIDE HERE. Measured on this machine:
                # `uwsm-app -- touch /tmp/probe` prints "Failed to connect to
                # user scope bus via local transport", creates no file, and
                # EXITS 0. Every app launch in Omarchy goes through it -- 38
                # call sites, including omarchy-launch-terminal, -browser,
                # -editor, the menu and the bar's app library -- so without this
                # SUPER+Return and every other launch keybind silently does
                # nothing, and the exit 0 means nothing anywhere reports it.
                #
                # Shimmed at uwsm-app rather than at the 29 scripts that call
                # it: every real invocation in the tree is one of two forms --
                # `uwsm-app -- CMD ARGS...` in shell scripts (verified by
                # enumerating all of them; no -s/-a slice flags) or the QML
                # argv-list form ["uwsm-app", "--", ...] -- so two
                # replacements cover all of them and there is one place to
                # delete when a user manager ever exists.
                #
                # Not a PATH shim, for the reason the rest of this block is not
                # either: the bar and the menu resolve it too, and a store
                # replacement covers callers that never saw the session PATH.
                #
                # What is genuinely lost is uwsm's per-app app.slice scope --
                # each app in its own cgroup, so an OOM kills one app instead of
                # the session. Shepherd has no equivalent, and `setsid` at least
                # keeps the caller's exit from taking the app with it (the
                # launch scripts already prepend it).
                # Installed under a DIFFERENT name and substituted into the
                # callers, rather than shipped as bin/uwsm-app.
                #
                # The obvious version of this -- drop a uwsm-app into
                # $out/bin -- fails the profile build, and that failure is worth
                # recording because it was the plan until the builder rejected
                # it: uwsm is itself in passthru.runtimeDeps, so the real
                # /nix/store/...-uwsm-0.26.7/bin/uwsm-app and ours are two
                # buildEnv paths claiming bin/uwsm-app and home-manager-path
                # exits 25 with "two given paths contain a conflicting subpath".
                #
                # Even had it linked, it would not have WORKED: the session
                # launcher puts $hm_profile/bin ahead of $omarchy_path/bin, so
                # the real uwsm-app -- the broken one -- wins the PATH lookup
                # and the shim is never reached. Verified: the profile's
                # bin/uwsm-app resolves into the uwsm package.
                #
                # So the callers are rewritten to name omarchy-guix-app, which
                # collides with nothing and cannot be shadowed. Every real
                # invocation is the same `uwsm-app -- ` prefix, so this is a
                # single textual substitution across the tree.
                install -Dm755 ${uwsmAppShim} $out/share/omarchy/bin/omarchy-guix-app
                ln -s ../share/omarchy/bin/omarchy-guix-app $out/bin/omarchy-guix-app

                # Rewrite every caller. grep -l rather than a fixed file list so
                # a new launch script in a future Omarchy is covered too, and a
                # count assertion so that "it silently matched nothing" -- the
                # failure mode this whole file is built to avoid -- is a build
                # error instead.
                # Omarchy 4.6 also passes systemd scope properties, as in
                # `uwsm-app -p OOMPolicy=continue -- CMD` (omarchy-launch-terminal,
                # omarchy-launch-floating-terminal-with-presentation). With no
                # systemd scope the properties mean nothing, so drop them and
                # let the plain rewrite below match.
                grep -rlE 'uwsm-app (-p [^ ]+ )+-- ' \
                  $out/share/omarchy/bin $out/share/omarchy/shell \
                  $out/share/omarchy/default 2>/dev/null \
                  | while read -r caller; do
                      sed -E -i 's/uwsm-app (-p [^ ]+ )+-- /uwsm-app -- /g' "$caller"
                    done

                mapfile -t uwsm_callers < <(grep -rl 'uwsm-app -- ' \
                  $out/share/omarchy/bin $out/share/omarchy/shell \
                  $out/share/omarchy/default 2>/dev/null || true)
                if [ ''${#uwsm_callers[@]} -lt 25 ]; then
                  echo "only ''${#uwsm_callers[@]} uwsm-app callers found; expected ~33." >&2
                  echo "the Guix uwsm shim in modules/omarchy.nix is stale." >&2
                  exit 1
                fi
                for caller in "''${uwsm_callers[@]}"; do
                  substituteInPlace "$caller" \
                    --replace-fail 'uwsm-app -- ' 'omarchy-guix-app -- '
                done

                # The QML argv form, which is a list and so has no ' -- ' to
                # match: ["uwsm-app", "--", "nautilus", ...]. In 4.6.0-rc1
                # these call sites live in services/AppLibrary.qml,
                # plugins/agents/Panel.qml, plugins/panels/fingerprint/Panel.qml
                # and plugins/panels/dropbox/Service.qml; grep -rl keeps the
                # rewrite covering whatever a future Omarchy adds, and the
                # count assertion makes "it silently matched nothing" a build
                # error.
                mapfile -t qml_callers < <(grep -rl '"uwsm-app"' \
                  $out/share/omarchy/shell $out/share/omarchy/bin \
                  $out/share/omarchy/default 2>/dev/null || true)
                if [ ''${#qml_callers[@]} -eq 0 ]; then
                  echo "no argv-form uwsm-app callers found; the QML rewrite in" >&2
                  echo "modules/omarchy.nix matched nothing." >&2
                  exit 1
                fi
                for qcaller in "''${qml_callers[@]}"; do
                  substituteInPlace "$qcaller" \
                    --replace-fail '"uwsm-app"' '"omarchy-guix-app"'
                done

                # Audio restart, via herd instead of systemctl --user.
                #
                # The script's restart function is the only systemd-bound part;
                # its USB-recovery and wpctl health logic below that is
                # service-manager agnostic and worth keeping, so this replaces
                # four commands rather than the file.
                #
                # The three units map one-to-one onto shepherd services of the
                # same name minus `.service` (verified with `herd status`:
                # pipewire, pipewire-pulse, wireplumber are all present), which
                # is why ''${services[@]/.service/} works as the translation.
                #
                # herd has no `cancel`, `kill --kill-whom` or `reset-failed`, so
                # the forced-down path becomes stop-then-start. That is weaker
                # than SIGKILL for a genuinely wedged process, and it is the one
                # behaviour difference: a wireplumber stuck in D-state will not
                # be forced down by this. The USB reset logic further down the
                # script -- which is the actual remedy for stuck USB audio, and
                # the reason the script exists -- still runs.
                audio=$out/share/omarchy/bin/omarchy-restart-audio
                if [ ! -e "$audio" ]; then
                  echo "omarchy-restart-audio no longer exists; the Guix herd" >&2
                  echo "override in modules/omarchy.nix is stale." >&2
                  exit 1
                fi
                substituteInPlace "$audio" \
                  --replace-fail \
                    'if timeout 25s systemctl --user restart "''${services[@]}"; then' \
                    'if timeout 25s herd restart "''${services[@]/.service/}"; then' \
                  --replace-fail \
                    'systemctl --user cancel >/dev/null 2>&1 || true' \
                    ': # no herd equivalent for `systemctl --user cancel`' \
                  --replace-fail \
                    'systemctl --user kill --kill-whom=all --signal=KILL "''${services[@]}" >/dev/null 2>&1 || true' \
                    'for s in "''${services[@]/.service/}"; do herd stop "$s" >/dev/null 2>&1 || true; done' \
                  --replace-fail \
                    'systemctl --user reset-failed "''${services[@]}" >/dev/null 2>&1 || true' \
                    ': # herd has no failed-state to reset' \
                  --replace-fail \
                    'timeout 25s systemctl --user start pipewire.service pipewire-pulse.service wireplumber.service' \
                    'timeout 25s herd start pipewire && timeout 25s herd start pipewire-pulse && timeout 25s herd start wireplumber'

                # Nothing may still name uwsm-app in executable code. The
                # exception is omarchy-agent-resume's probe for uwsm's
                # `uwsm-app-daemon-in`/`-out` FIFOs: under Guix they never
                # exist, so the probe stays false, the script spends its 10 s
                # wait and then resumes the agent anyway.
                if grep -rn 'uwsm-app' $out/share/omarchy/bin $out/share/omarchy/shell \
                     | grep -vE '^\S+:[0-9]+:\s*#' | grep -v 'uwsm-app-daemon-' | grep -q .; then
                  echo "uwsm-app still referenced in executable code after rewrite:" >&2
                  grep -rn 'uwsm-app' $out/share/omarchy/bin $out/share/omarchy/shell \
                    | grep -vE '^\S+:[0-9]+:\s*#' | grep -v 'uwsm-app-daemon-' >&2
                  exit 1
                fi

                # Wait for the detached sender so failures reach the caller.
                substituteInPlace "$out/share/omarchy/bin/omarchy-menu-share" \
                  --replace-fail \
                    'systemd-run --user --quiet --collect localsend --headless send' \
                    'exec setsid --fork --wait localsend --headless send'

                substituteInPlace "$out/share/omarchy/bin/omarchy-update-time" \
                  --replace-fail \
                    'sudo systemctl restart systemd-timesyncd' \
                    '/run/privileged/bin/sudo /run/current-system/profile/bin/herd restart ntpd'

                # Log out, reboot and shut down, without the systemd user manager.
                #
                # Omarchy 4.5 folds the old omarchy-system-{logout,reboot,shutdown}
                # scripts into one `omarchy-system <action>`. Run bare, it
                # re-executes itself through `systemd-run --user` so that closing
                # the calling terminal cannot kill it; that exits 1 here (the
                # same user-scope-bus failure), so the power menu did nothing.
                # setsid --fork gives the same property without a user manager.
                #
                # reboot and shutdown go through loginctl BY ABSOLUTE PATH.
                # `loginctl` on the session PATH resolves to the SYSTEMD one from
                # the Home Manager profile (systemd is in the omarchy package's
                # runtimeDeps), and that binary refuses to run without systemd as
                # PID 1. /run/current-system/profile/bin is Guix's elogind, whose
                # daemon owns the session, and it survives reconfigures.
                # pkaction reports org.freedesktop.login1.power-off as `implicit
                # active: yes`, so an active session needs no password.
                #
                # Shutdown wraps itself in systemd-inhibit to hold off lid
                # handling; elogind-inhibit is the same tool for elogind.
                #
                # Logout uses the Lua dispatcher `hl.dsp.exit()` instead of
                # `uwsm stop`, which needs a systemd user manager.
                # omarchy-session execs Hyprland through start-hyprland, so its
                # normal exit returns the seat to the greeter.
                #
                # The script already waits for windows to close before it runs
                # the command, so the old 2-second defer is no longer needed.
                system=$out/share/omarchy/bin/omarchy-system
                if [ ! -e "$system" ]; then
                  echo "omarchy-system no longer exists; the Guix logout, reboot" >&2
                  echo "and shutdown override in modules/omarchy.nix is stale." >&2
                  exit 1
                fi
                # nixarchy's 1659-system-authorise-first-edge patch (the -edge
                # variant, for 4.6.0-rc1 and newer; adds a firmware case too)
                # schedules reboot and shutdown through logind first
                # ("''${command[@]}" --when=+5s) and then runs the command only
                # for logout. elogind has no scheduled shutdown, so the schedule
                # becomes a no-op and every action runs its command at the end,
                # as before that patch; loginctl still checks authorisation.
                # firmware goes through elogind's loginctl as well; if elogind's
                # version lacks --firmware-setup that action fails at RUNTIME,
                # not silently, and the rest of the menu is unaffected.
                substituteInPlace "$system" \
                  --replace-fail \
                    'logout) command=(uwsm stop) ;;' \
                    'logout) command=(hyprctl dispatch "hl.dsp.exit()") ;;' \
                  --replace-fail \
                    'reboot) command=(systemctl reboot --no-wall) ;;' \
                    'reboot) command=(/run/current-system/profile/bin/loginctl reboot) ;;' \
                  --replace-fail \
                    'firmware) command=(systemctl reboot --firmware-setup --no-wall) ;;' \
                    'firmware) command=(/run/current-system/profile/bin/loginctl reboot --firmware-setup) ;;' \
                  --replace-fail \
                    'shutdown) command=(systemctl poweroff --no-wall) ;;' \
                    'shutdown) command=(/run/current-system/profile/bin/loginctl poweroff) ;;' \
                  --replace-fail \
                    '"''${command[@]}" --when=+5s || return $?' \
                    ':' \
                  --replace-fail \
                    '  if [[ $action != "logout" ]] || "''${command[@]}"; then' \
                    '  if "''${command[@]}"; then' \
                  --replace-fail \
                    'systemd-inhibit --what=' \
                    '/run/current-system/profile/bin/elogind-inhibit --what=' \
                  --replace-fail \
                    'systemd-run --user --collect --quiet --property=Type=exec \' \
                    'setsid --fork \' \
                  --replace-fail \
                    '--property=RuntimeMaxSec=''${OMARCHY_SYSTEM_TIMEOUT:-30s} "''${stop_post[@]}" \' \
                    '\' \
                  --replace-fail \
                    '--setenv=PATH --setenv=HYPRLAND_INSTANCE_SIGNATURE --setenv=OMARCHY_PATH' \
                    '--'
                if grep -nE 'systemd-run|systemd-inhibit|systemctl|uwsm' "$system" \
                     | grep -vE '^[0-9]+:\s*#' | grep -q .; then
                  echo "omarchy-system still calls systemd or uwsm after the Guix override:" >&2
                  grep -nE 'systemd-run|systemd-inhibit|systemctl|uwsm' "$system" >&2
                  exit 1
                fi

                # Package, update, DNS, channel and Plymouth flows, for Guix.
                #
                # Upstream drives yay/pacman and nixarchy drives /etc/nixos and
                # ~/.config/nixarchy/apps.nix, none of which exist here. The
                # Install and Remove menus edit den's modules/omarchy-apps.json
                # and deploy Home Manager; Update deploys den. Whole scripts are
                # replaced because nothing in them applies on Guix.
                ${lib.concatStrings (lib.mapAttrsToList (name: drv: ''
                    target=$out/share/omarchy/bin/${name}
                    if [ ! -e "$target" ]; then
                      echo "${name} no longer exists; the Guix replacement in modules/omarchy.nix is stale." >&2
                      exit 1
                    fi
                    install -m755 ${drv} "$target"
                    substituteInPlace "$target" \
                      --replace-quiet @table@ "$out/share/omarchy/nixarchy-arch-packages.tsv"
                  '')
                  guixPkgScriptDrvs)}
                install -Dm755 ${superwhisperAutostart} "$out/share/omarchy/bin/omarchy-superwhisper-autostart"

                # Timezones from tzdata instead of timedatectl, applied by
                # rewriting (timezone ...) in den's guix/system.scm.
                substituteInPlace "$out/share/omarchy/bin/omarchy-menu-timezone" \
                  --replace-fail 'timedatectl list-timezones' \
                    "awk '!/^#/ { print \$3 }' ${pkgs.tzdata}/share/zoneinfo/zone.tab | sort" \
                  --replace-fail 'omarchy-notification-send "Timezone is part of your configuration: set time.timeZone = \"$timezone\"; then Apply changes"' \
                    'exec omarchy-launch-floating-terminal-with-presentation "${setTimezone} $(printf %q "$timezone")"'

                # Reminders as detached sleepers instead of systemd-run timers.
                substituteInPlace "$out/share/omarchy/bin/omarchy-reminder" \
                  --replace-fail \
                    $'done < <(systemctl --user list-timers --all --output=json "omarchy-reminder-*.timer" 2>/dev/null | jq -r \'.[] | [.unit, .next] | @tsv\')' \
                    'done < <(${reminderRun} --list)' \
                  --replace-fail \
                    $'units=$(systemctl --user list-timers --all --no-legend --no-pager "omarchy-reminder-*.timer" 2>/dev/null | awk \'{ print $(NF - 1), $NF }\')' \
                    'units=$(${reminderRun} --clear)' \
                  --replace-fail \
                    'systemd-run --user --quiet --collect --on-active="''${minutes}m" --unit="$unit" \' \
                    '${reminderRun} "$reminder_dir/$unit" "$((minutes * 60))" \' \
                  --replace-fail 'xargs -r systemctl --user stop <<<"$units" || true' ':'

                # Crash capture watches systemd-coredump's journal; Guix has neither.
                substituteInPlace "$out/share/omarchy/bin/omarchy-toggle-crash-capture" \
                  --replace-fail 'systemctl --user stop omarchy-crash-watch.service' ':' \
                  --replace-fail 'systemctl --user start omarchy-crash-watch.service' \
                    'omarchy-notification-send -g "$CRASH_GLYPH" "Crash capture needs systemd-coredump, which Guix does not run"; exit 0'

                # XCompose: no fcitx5 user unit. Restart fcitx5 directly if it
                # is installed; otherwise apps read ~/.XCompose when they start.
                substituteInPlace "$out/share/omarchy/bin/omarchy-restart-xcompose" \
                  --replace-fail 'systemctl --user stop omarchy-fcitx5.service' ':' \
                  --replace-fail 'systemctl --user start omarchy-fcitx5.service' \
                    'if command -v fcitx5 >/dev/null 2>&1; then setsid --fork fcitx5 -d >/dev/null 2>&1; else omarchy-notification-send "XCompose saved" "Apps read it when they next start."; fi'

                for f in omarchy-reminder omarchy-toggle-crash-capture omarchy-restart-xcompose \
                         omarchy-menu-timezone ${lib.concatStringsSep " " (lib.attrNames guixPkgScriptDrvs)}; do
                  if grep -nE 'systemctl|systemd-run|timedatectl|pacman|yay |nixos-rebuild' \
                       "$out/share/omarchy/bin/$f" | grep -vE '^[0-9]+:\s*#' | grep -q .; then
                    echo "$f still calls systemd, pacman or NixOS tools after the Guix override:" >&2
                    grep -nE 'systemctl|systemd-run|timedatectl|pacman|yay |nixos-rebuild' "$out/share/omarchy/bin/$f" >&2
                    exit 1
                  fi
                done

                # The menu button wears the Guix logo instead of nixarchy's
                # NixOS snowflake. The logo is wider than tall, so fit it.
                menuWidget="$out/share/omarchy/shell/plugins/menu/BarWidget.qml"
                sed -Ei 's|source: "file:///nix/store/[^"]*nix-snowflake\.png"|source: "file://${guixMenuIcon}"\n      fillMode: Image.PreserveAspectFit|' "$menuWidget"
                grep -qF '${guixMenuIcon}' "$menuWidget" || {
                  echo "menu BarWidget.qml no longer names the snowflake PNG; update the Guix icon patch" >&2
                  exit 1
                }

                # Agent-unlock boots (guix/agent-unlock.sh) skip the disk
                # passphrase and GDM autologs in, so the session starts locked
                # and only an agent-boot lock may be released over IPC
                # (`omarchy-shell lock unlock`, as the session user). A lock the
                # user or idle timer took still needs the password.
                lock=$out/share/omarchy/shell/plugins/lock/Service.qml
                substituteInPlace "$lock" \
                  --replace-fail \
                    $'  property bool strandedLockResolved: false' \
                    $'  property bool strandedLockResolved: false\n  property bool agentBootLock: false\n  property bool agentBootChecked: false\n\n  function checkAgentBoot() {\n    if (agentBootChecked || !passwordPamConfigured) return\n    agentBootChecked = true\n    agentBootLockProc.running = true\n  }' \
                  --replace-fail \
                    $'    strandedLockRetryTimer.rearm()\n    checkStrandedLock()\n  }' \
                    $'    strandedLockRetryTimer.rearm()\n    checkStrandedLock()\n    checkAgentBoot()\n  }' \
                  --replace-fail \
                    $'    checkStrandedLock()\n  }\n\n  ShellIpc {' \
                    $'    checkStrandedLock()\n    checkAgentBoot()\n  }\n\n  Process {\n    id: agentBootLockProc\n    command: ["${agentBootLockCheck}"]\n    onExited: function(exitCode) {\n      if (exitCode !== 0 || root.currentlyLocked()) return\n      root.logEvent("lock-requested: agent-boot")\n      root.agentBootLock = root.beginLock()\n    }\n  }\n\n  ShellIpc {' \
                  --replace-fail \
                    $'    function isLocked(): string {' \
                    $'    function unlock(): string {\n      if (!root.currentlyLocked()) return "not-locked"\n      if (!root.agentBootLock) return "denied"\n      root.agentBootLock = false\n      root.logEvent("unlock: agent-boot ipc")\n      root.finishUnlock()\n      return "ok"\n    }\n\n    function isLocked(): string {' \
                  --replace-fail \
                    $'    lockRequested = false\n    pendingSessionLock = false' \
                    $'    lockRequested = false\n    agentBootLock = false\n    pendingSessionLock = false'

                PATH=${lib.makeBinPath [pkgs.util-linux]}:$PATH \
                  ${pkgs.bash}/bin/bash ${../scripts/test-omarchy-share.sh} "$out/share/omarchy"
              '';
            postFixup =
              (old.postFixup or "")
              + ''
                OMARCHY_PATH="$out/share/omarchy" \
                  PATH=${lib.makeBinPath [pkgs.util-linux pkgs.psmisc pkgs.python3 pkgs.ripgrep pkgs.jq pkgs.shellcheck]}:$PATH \
                  ${pkgs.shellcheck}/bin/shellcheck \
                    ${../scripts/test-omarchy-superwhisper.sh} \
                    ${superwhisperService} ${denApps} \
                    "$out/share/omarchy/bin/omarchy-install-dictation-superwhisper" \
                    "$out/share/omarchy/bin/omarchy-remove-dictation-superwhisper" \
                    "$out/share/omarchy/bin/omarchy-dictation-superwhisper" \
                    "$out/share/omarchy/bin/omarchy-superwhisper-autostart"
                OMARCHY_PATH="$out/share/omarchy" \
                  PATH=${lib.makeBinPath [pkgs.util-linux pkgs.psmisc pkgs.python3 pkgs.ripgrep pkgs.jq pkgs.shellcheck]}:$PATH \
                  ${pkgs.bash}/bin/bash ${../scripts/test-omarchy-superwhisper.sh} \
                    "$out/share/omarchy" ${superwhisperService} ${denApps} ${pkgs.psmisc}/bin/fuser \
                    "$out/share/omarchy/bin/omarchy-superwhisper-autostart"
              '';
          });
      };

      # Use the caller's graphical session instead of probing a systemd user bus.
      home.activation.nixarchySyncSession = lib.mkForce (lib.hm.dag.entryAfter ["reloadSystemd" "nixarchySeed"] ''
        if [[ -n "''${WAYLAND_DISPLAY:-}" ]]; then
          PATH="${config.programs.nixarchy.package}/bin:${lib.makeBinPath config.programs.nixarchy.package.passthru.runtimeDeps}:$PATH" \
            run ${config.programs.nixarchy.package}/bin/nixarchy-shell-session sync --if-running
        fi
      '');

      # Omarchy's GTK light/dark follow.
      #
      # Upstream ships this as systemd.user.services.omarchy-theme-gnome, which
      # the HM module still writes into ~/.config/systemd/user -- inert here,
      # because nothing reads that directory on this machine.
      #
      # Not a Guix Home shepherd service either: that shepherd starts at LOGIN,
      # before any compositor or theme state exists.
      #
      # `post-boot`, not `theme-changed`. Omarchy has no theme-changed event:
      # omarchy-hook is called with exactly post-boot, theme-set, font-set,
      # battery-low and pre-refresh-pacman (grepped across the 4.0.4 tree), and
      # a hook file under any other name is never read -- so the first version
      # of this was dead code that silently did nothing. A theme-set hook would
      # also be redundant: omarchy-theme-set already runs
      # omarchy-theme-set-gnome and omarchy-cursor-set itself from
      # post_theme_commands (bin/omarchy-theme-set:318-339). What is actually
      # missing on Guix is the once-per-session apply that the systemd unit did,
      # and post-boot is exactly that -- autostart.lua:13 fires it two seconds
      # into the session.
      #
      # The `.d` directory rather than the bare file: it is the documented
      # extension point, and it leaves the single-file path free for the user.
      #
      # Written by activation rather than xdg.configFile because Omarchy
      # documents ~/.config/omarchy/hooks as user-editable, and an
      # xdg.configFile entry is a read-only store symlink. Never overwrites, for
      # the same reason.
      home.activation.omarchyGuixThemeHook = lib.hm.dag.entryAfter ["nixarchySeed"] ''
        hook_dir="${config.xdg.configHome}/omarchy/hooks/post-boot.d"
        hook="$hook_dir/10-guix-apply-gnome-theme"
        if [ ! -e "$hook" ]; then
          run mkdir -p "$hook_dir"
          run install -m 644 ${
          pkgs.writeText "omarchy-post-boot-gnome-theme" ''
            # Apply the current theme's light/dark mode to GTK and the cursor.
            #
            # On NixOS this is systemd.user.services.omarchy-theme-gnome.
            # There is no systemd user manager on Guix System, so it runs once
            # per session from Omarchy's own post-boot hook instead.
            omarchy-theme-set-gnome || true
            omarchy-cursor-set || true
          ''
        } "$hook"
        fi
      '';

      # Ensure Omarchy's mutable ~/.config/chromium-flags.conf carries the shared
      # Intel UHD 620 GPU/VA-API flags without turning the file into a read-only
      # store symlink (omarchy-chromium-add-feature and extension installers edit
      # it in place). nixarchy's chromium wrapper merges multiple
      # --enable-features= lines and deduplicates entries automatically.
      home.activation.chromiumPerfFlags = let
        perfFlags = chromiumPerf.mkFlags {inherit lib;};
      in
        lib.hm.dag.entryAfter ["nixarchySeed"] ''
          conf="${config.xdg.configHome}/chromium-flags.conf"
          run mkdir -p "$(dirname "$conf")"
          if [ ! -e "$conf" ]; then
            run touch "$conf"
          fi
          if [ -w "$conf" ]; then
            ${lib.concatMapStringsSep "\n" (flag: ''
              if ! ${pkgs.gnugrep}/bin/grep -Fqx -- ${lib.escapeShellArg flag} "$conf"; then
                if [ -z "''${DRY_RUN:-}" ]; then
                  printf '%s\n' ${lib.escapeShellArg flag} >> "$conf"
                fi
              fi
            '')
            perfFlags}
          fi
        '';

      home.activation.omarchyGuixSuperwhisperHook = lib.hm.dag.entryAfter ["nixarchySeed"] ''
        hook_dir="${config.xdg.configHome}/omarchy/hooks/post-boot.d"
        hook="$hook_dir/20-guix-superwhisper"
        if [ ! -e "$hook" ]; then
          run mkdir -p "$hook_dir"
          run install -m 644 ${
          pkgs.writeText "omarchy-post-boot-superwhisper" ''
            "$HOME/.local/state/nix/profiles/home-manager/home-path/share/omarchy/bin/omarchy-superwhisper-autostart"
          ''
        } "$hook"
        fi
      '';

      # Omarchy's plain neovim wins over Home Manager's wrapped one.
      #
      # Both are named `neovim-0.12.5` and they are DIFFERENT builds, so
      # home.packages holding both is a real buildEnv conflict -- it fails the
      # profile build with "two given paths contain a conflicting subpath"
      # naming the same version twice. Measured: of the 13 duplicated package
      # names this aspect introduces, neovim is the only one whose two entries
      # resolve to different store paths. The other twelve (bat, btop, eza, fzf,
      # git, jq, lazygit, man-db, starship, tmux, wl-clipboard, zoxide) are the
      # identical path listed twice and Nix dedupes them, so the programs.*
      # blocks configuring them are deliberately left alone -- dropping those
      # would delete real configuration (the dracula tmux theme,
      # resurrect/continuum, btop's vim_keys, the git identity) to fix a
      # conflict that does not exist.
      #
      # mkForce here rather than editing modules/terminal.nix, because that
      # aspect is also applied to dktaohan@M-02877, which has no Omarchy and
      # would just lose its editor.
      #
      # What is actually given up is small: terminal.nix sets only enable,
      # vimAlias, vimdiffAlias and withRuby/withPython3 = false -- no plugins
      # and no extraConfig. `nvim` still comes from Omarchy's runtimeDeps; the
      # two aliases are the only casualty, so they are restored below.
      # ~/.config/nvim itself is untouched either way: nixarchy's `neovim`
      # option defaults to "theme-only", which links a colourscheme and writes
      # nothing else.
      programs.neovim.enable = lib.mkForce false;
      home.shellAliases = {
        vim = "nvim";
        vimdiff = "nvim -d";
      };

      # Nixi, nixarchy's default-on beginner guide, is off here because one of
      # its QML files cannot work on this machine. MenuSearch.qml:21 is a
      # literal `import "file:///run/current-system/sw/share/omarchy/shell/
      # plugins/menu/MenuModel.js"` -- a NixOS system-profile path, hardcoded
      # upstream in nixi-nixarchy itself, with no option to redirect it.
      # /run/current-system on Guix System is a Guix system generation and has
      # no `sw`, so the import resolves to nothing and the shell log carried
      # `Type Conversation unavailable`, `Type MenuSearch unavailable` and
      # `No such file or directory` on every start (measured 2026-09-19).
      #
      # Nothing in Omarchy's own bar, menu or session depends on it: the guide
      # is a nixarchy addition, and upstream's module is entirely
      # `lib.mkIf cfg.enable`, so false leaves no plugin, timer, activation
      # step or package behind. Off is therefore the minimal correct state --
      # a broken card that logs four errors a start is worse than no card.
      services.nixi.enable = false;

      # Which portal backend answers which interface, for this session.
      #
      # Needed because UseIn= does not line up. The backends are installed
      # Guix-side (see guix/system.scm), and there:
      #   hyprland.portal  UseIn=wlroots;Hyprland;sway;...  Screenshot,
      #                    ScreenCast, GlobalShortcuts
      #   gtk.portal       UseIn=gnome                      FileChooser + 11 more
      #
      # The session exports XDG_CURRENT_DESKTOP=Hyprland, so gtk.portal is not
      # selected at all and FileChooser has no implementation -- every GTK
      # open/save dialog and omarchy-file-select would fail. Guix's gtk.portal
      # says gnome because that is the desktop Guix ships it for; it is not a
      # GNOME-specific implementation.
      #
      # portals.conf is the supported instrument for exactly this and it
      # overrides UseIn. Confirmed against the running frontend rather than
      # assumed: xdg-desktop-portal 1.22.1 (>= the 1.17 that introduced it), and
      # its binary contains both the "%s-portals.conf" pattern and the notice
      # that this is "the preferred method to match portal implementations to
      # desktop environments".
      #
      # A user config file rather than a Guix-side one, unlike the backends
      # themselves: the frontend reads ~/.config/xdg-desktop-portal directly, so
      # the profile-visibility problem that forces the packages Guix-side does
      # not apply here.
      #
      # org.freedesktop.impl.portal.Settings is deliberately left to gtk too: it
      # is what carries the light/dark preference to GTK4 and Chromium, and the
      # hyprland backend does not implement it.
      #
      # FileChooser goes to Folio, Omarchy's file manager, through its
      # `folio chooser` backend. The frontend finds folio.portal in
      # home-path/share, because its XDG_DATA_DIRS starts there. The D-Bus
      # service that starts the backend is linked below.
      xdg.configFile."xdg-desktop-portal/hyprland-portals.conf".text = ''
        [preferred]
        default=gtk
        org.freedesktop.impl.portal.Screenshot=hyprland
        org.freedesktop.impl.portal.ScreenCast=hyprland
        org.freedesktop.impl.portal.GlobalShortcuts=hyprland
        org.freedesktop.impl.portal.FileChooser=folio
      '';

      # Go Mobile bar widget plugin for Omarchy's Quickshell bar.
      xdg.configFile."omarchy/plugins/worldofgeese.go-mobile".source = ../plugins/omarchy-go-mobile;

      # Folio's D-Bus services, where the session bus can find them.
      #
      # The session bus reads the share/dbus-1/services of the XDG_DATA_DIRS
      # that it started with, and that list does not include
      # home-path/share (see the portal note in guix/system.scm).
      # $XDG_DATA_HOME/dbus-1/services is a standard session service
      # directory, so the links go there. On NixOS, nixarchy gets the same
      # result from the system path.
      #
      # org.freedesktop.impl.portal.desktop.folio starts `folio chooser`,
      # the FileChooser backend. org.freedesktop.FileManager1 makes Folio the
      # handler for "show in folder" requests from other apps.
      xdg.dataFile =
        lib.genAttrs [
          "dbus-1/services/org.freedesktop.impl.portal.desktop.folio.service"
          "dbus-1/services/org.freedesktop.FileManager1.service"
        ] (path: {source = "${folio}/share/${path}";})
        // {
          # Disambiguate the native/Electron ChatGPT Desktop package from
          # Omarchy's built-in Chromium webapp entry (both ship Name=ChatGPT).
          "applications/chatgpt.desktop".source = pkgs.runCommand "chatgpt-desktop-entry" {} ''
            substitute ${nixarchyPkgs.chatgpt}/share/applications/chatgpt.desktop "$out" \
              --replace-fail 'Name=ChatGPT' 'Name=ChatGPT (Desktop)'
          '';
          "applications/omarchy-ChatGPT.desktop".source = pkgs.runCommand "omarchy-chatgpt-desktop-entry" {} ''
            substitute ${config.programs.nixarchy.package}/share/applications/omarchy-ChatGPT.desktop "$out" \
              --replace-fail 'Name=ChatGPT' 'Name=ChatGPT (Web)'
          '';
        };

      # Folio's keys and its dialog window rule, in the user Hyprland config.
      #
      # ~/.config/hypr/*.lua is Omarchy's mutable per-user config, which
      # nixarchySeed copies once. It is not a store symlink, so the lines go
      # into a marker-delimited block, the same way as the
      # autostartHyprland activation in modules/workstation.nix. If the
      # activation runs again, it writes the block again and does not add
      # duplicate lines.
      #
      # - SUPER+SHIFT+F opens Folio. Omarchy 4.5.0 binds it to
      #   omarchy-launch-nautilus.
      # - SUPER+ALT+SHIFT+F opens Nautilus. Omarchy binds it to
      #   nautilus-cwd. Nautilus stays as the fallback for drag and drop.
      # - SUPER+F stays as Full screen. Omarchy 4.5.0 binds no file manager
      #   to it.
      # - Folio's Open/Save dialogs have the app id folio-chooser. Omarchy
      #   floats them with the same rule.
      home.activation.omarchyGuixFolio = let
        bindings = pkgs.writeText "folio-bindings.lua" ''
          o.rebind("SUPER + SHIFT + F", "File manager", { launch = "folio" })
          o.rebind("SUPER + ALT + SHIFT + F", "File manager (Nautilus)", { omarchy = "nautilus" })
        '';
        windowRules = pkgs.writeText "folio-window-rules.lua" ''
          o.window("folio-chooser", { tag = "+floating-window" })
        '';
      in
        lib.hm.dag.entryAfter ["nixarchySeed"] ''
          folio_block() {
            file="$1" body="$2"
            begin_marker="-- BEGIN home-manager folio"
            end_marker="-- END home-manager folio"
            if [[ -v DRY_RUN ]]; then
              echo "Would write the home-manager folio block in $file"
            elif [ -f "$file" ]; then
              tmp="$(mktemp)"
              ${pkgs.gawk}/bin/awk -v begin="$begin_marker" -v end="$end_marker" '
                $0 == begin { skip = 1; next }
                $0 == end   { skip = 0; next }
                skip { next }
                { a[++n] = $0 }
                END { while (n > 0 && a[n] == "") n--; for (i = 1; i <= n; i++) print a[i] }
              ' "$file" > "$tmp"
              {
                echo ""
                echo "$begin_marker"
                cat "$body"
                echo "$end_marker"
              } >> "$tmp"
              cat "$tmp" > "$file"
              rm -f "$tmp"
            fi
          }
          folio_block "${config.xdg.configHome}/hypr/bindings.lua" ${bindings}
          folio_block "${config.xdg.configHome}/hypr/hyprland.lua" ${windowRules}
        '';

      # The schemas omarchy-theme-set-gnome writes into. Without them every
      # `gsettings set org.gnome.desktop.interface ...` is a silent no-op --
      # nixarchy's NixOS module documents that exact failure as a dark theme
      # leaving GTK apps and Chromium in light mode. NixOS supplies them through
      # environment.systemPackages; standalone Home Manager has to ask.
      #
      # Only the packages NOT already in passthru.runtimeDeps are listed. glib,
      # libnotify and xdg-terminal-exec are already there (checked against the
      # 69-entry list, after first getting this wrong) and adding them again
      # would be a buildEnv conflict.
      # The font every terminal config Omarchy ships names by family.
      #
      # foot.ini, kitty.conf, alacritty.toml, ghostty/config and
      # default/foot/screensaver.ini all say `JetBrainsMono Nerd Font`, and
      # nothing in passthru.runtimeDeps supplies a font at all (the only
      # font-ish entry is fontconfig itself, checked). nixarchy's NixOS half
      # installs it through fonts.packages, which does not exist here.
      #
      # Measured in a real seat0 session 2026-09-20: `fc-list` matched 0
      # "JetBrainsMono Nerd" families, so foot fell back to Noto Sans and
      # warned "font does not appear to be monospace" -- a proportional
      # terminal. Guix's own JetBrains Mono is installed and is what the
      # generic `monospace` alias resolves to, but it is NOT the Nerd Font
      # patched build, so the glyphs the bar and the terminal prompt draw from
      # the private use area still render as tofu without this.
      #
      # Only this one font, not the rest of nixarchy's fonts.packages list:
      # Noto (sans, serif, CJK, colour emoji) is already installed on this
      # machine through Guix Home, and Liberation is referenced solely by
      # default/fontconfig/conf.avail/50-omarchy.conf, which is upstream's
      # /etc/fonts/conf.d drop-in and is deliberately not installed here --
      # ~/.config/fontconfig/fonts.conf already assigns the three generic
      # families, and FONTCONFIG_FILE in the session launcher is what makes
      # those assignments take effect.
      #
      # Omarchy's own icon font needs nothing: it travels inside the package at
      # share/fonts/truetype/omarchy.ttf, and fonts.conf already lists the
      # profile's share/fonts as a <dir>, so `fc-list` finds it (verified).
      #
      # perl is a runtime dependency Omarchy's runtimeDeps list does not carry,
      # and its absence is silent until a menu needs it: omarchy-menu-select
      # builds its JSON payload with perl and dies at "perl: command not found"
      # (line 75), so every menu routed through it fails with no menu and no
      # visible error. Four Omarchy scripts shell out to perl --
      # omarchy-menu-select, omarchy-menu-input, omarchy-theme-bg-current and
      # omarchy-games-retro-install -- and none of their features work without
      # it. Not in passthru.runtimeDeps (verified: no bin/perl lands in the
      # profile otherwise), so listing it here cannot conflict. Confirmed
      # 2026-10-13: with perl on PATH, `omarchy-menu-keybindings` opens
      # omarchy.menu and waits for a selection; without it the process exits
      # before any panel opens (SUPER+K on the keybindings menu).
      home.packages = with pkgs;
        [
          gsettings-desktop-schemas
          gnome-themes-extra
          nerd-fonts.jetbrains-mono
          perl
          omarchyGoMobile
          # Folio, Omarchy's file manager. Not pkgs.folio: that is an
          # unrelated notes app. See the nixarchy-folio input in flake.nix.
          #
          # hiPrio because Folio and Nautilus both ship
          # share/dbus-1/services/org.freedesktop.FileManager1.service, which
          # is a buildEnv conflict. Folio's copy wins, which agrees with the
          # xdg.dataFile link above. All other Nautilus files stay.
          (lib.hiPrio folio)
        ]
        # What the Install menu added (scripts/omarchy-guix/den-apps.sh), as
        # nixpkgs attribute paths resolved against nixarchy's overlay so its
        # own apps (omacut, omawrite, ...) resolve too.
        ++ map (attr:
          lib.attrByPath (lib.splitString "." attr)
          (throw "modules/omarchy-apps.json: nixpkgs has no package ${attr}")
          nixarchyPkgs)
        (lib.importJSON ./omarchy-apps.json);
    };
  };
}
