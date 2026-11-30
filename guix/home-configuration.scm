(use-modules (json)
             (gnu home)
             (gnu packages)
             (gnu packages emacs-xyz)
             (gnu packages gnupg)
             (gnu services)
             (guix gexp)
             (gnu home services)
             (gnu home services fontutils)
             (gnu home services gnupg)
             (gnu home services desktop)
             (gnu home services mpv)
             (gnu home services xdg)
             (gnu home services containers)
             (gnu home services shepherd)
             (gnu services containers)
             (rde features)
             (rde features linux)
             (gnu home services shells))

(define my-rde-services
  (home-environment-user-services
   (rde-config-home-environment
    (rde-config
     (features
      (list (feature-pipewire)))))))

;;; --------------------------------------------------------------------------
;;; Model gateway facts
;;; --------------------------------------------------------------------------
;;
;; Guile cannot import Nix, so the gateway's address, ports, image, and mode
;; live in ../gateway.json and both substrates read that one file.  The Nix
;; side reads it in modules/gateway.nix; this is the Guix Home reader.
;;
;; This exists because the two substrates had already drifted: HEADROOM_MODE
;; was set on M-02877 with a written rationale and simply absent here, so this
;; machine silently ran headroom's built-in default mode -- no error, just a
;; different cost and cache-hit tradeoff.  Setting it from shared data is why
;; that cannot recur.
;;
;; See docs/adr/0001-gateway-facts-cross-the-guix-seam-as-json.md.
;; Refs: home-manager-0pr.2

(define gateway-facts
  (call-with-input-file
      ;; Relative to this file, so a worktree or branch build reads its own
      ;; gateway.json instead of silently borrowing the main checkout's.
      (string-append (dirname (current-filename)) "/../gateway.json")
    json->scm))

(define (gateway-object-ref obj key)
  "Look up KEY in one decoded JSON object.  guile-json 4 decodes objects to
alists, but other versions decode them to hash tables, and which one this
machine's Guix ships is not something the Nix side can check -- so accept
either rather than crashing a reconfigure on the wrong accessor."
  (cond
   ((hash-table? obj) (hash-ref obj key 'gateway-key-missing))
   ((list? obj)
    (let ((entry (assoc key obj)))
      (if (pair? entry) (cdr entry) 'gateway-key-missing)))
   (else 'gateway-key-missing)))

(define (gateway-ref . keys)
  "Follow KEYS through gateway.json, erroring loudly on a missing key rather
than quietly substituting #f into a container's environment."
  (let loop ((obj gateway-facts) (path keys))
    (if (null? path)
        obj
        (let ((value (gateway-object-ref obj (car path))))
          (if (eq? value 'gateway-key-missing)
              (error "gateway.json: missing key" (car path) keys)
              (loop value (cdr path)))))))

(define (gateway-port->string port)
  ;; guile-json returns exact integers for JSON integers.  Round-tripping
  ;; through inexact->exact keeps a port from ever rendering as "8787.0" if a
  ;; future reader hands back a float.
  (number->string (inexact->exact (round port))))

(define (gateway-publish-spec service)
  "Render podman's -p value for SERVICE as published on this machine.  An
empty host means all interfaces and yields a bare port pair; a non-empty one
yields the three-part form, e.g. 127.0.0.1:8787:8787."
  (let ((host (gateway-ref service "published" "mahakala" "host"))
        (port (gateway-ref service "published" "mahakala" "port"))
        (container-port (gateway-ref service "containerPort")))
    (string-append (if (string-null? host)
                       ""
                       (string-append host ":"))
                   (gateway-port->string port)
                   ":"
                   (gateway-port->string container-port))))

;; :latest on purpose, like headroom's image in gateway.json: the
;; container-updater service below pulls it daily and restarts signet when the
;; image changed. There is no digest pin and no rollback; the updater snapshots
;; ~/.agents/memory before each signet restart instead.
(define signet-image "ghcr.io/signet-ai/signet:latest")

;; Where the podman client records a container's host PID for its Shepherd
;; service to find. See the (pid-file ...) comments on the containers below.
(define (oci-container-pid-file name)
  (string-append (getenv "HOME") "/.local/state/" name ".pid"))

;; Every container, as (shepherd-service container-name image). The one-shot
;; `oci-images` service acquires the images, not the containers themselves: see
;; the comment on that service for why a container must never do the first
;; pull. `container-updater` keeps them current.
(define oci-containers
  (list (list "headroom" "headroom" (gateway-ref "headroom" "image"))
        (list "signet" "signet" signet-image)))

(define oci-images (map caddr oci-containers))

(home-environment
 (packages (append
            (specifications->packages
             (list "git"
                  "fd"
                  "openssh"
                  ;; Gas City dependencies
                  "tmux"
                  "lsof"
                  ;; direnv managed by Nix Home Manager with shell integration
                  "openssl"
                  "curl"
                  "racket"
                  "flatpak"
                  "xdg-utils"
                  "ncurses"
                  "gnome-tweaks"
                  "ripgrep"
                   ;; tools for gooseandquill.blog
                   "tidy-html"
                   "make"
                   "python"
                   ;; end tools for gooseandquill.blog
                   "emacs-all-the-icons"
                   "steam"
                   "vlc"
                     "font-jetbrains-mono"
                   "font-inter"
                   "font-google-noto" ;; display symbols normally in Doom Emacs
                   "font-noto-emoji"  ;; color emoji
                   "font-nerd-symbols" ;; icon glyphs for Doom Emacs nerd-icons
                  ;; podman provided by Guix System rootless-podman-service
                  ;; kind and helm consolidated to Nix HM workstation aspect
                  "pinentry-gnome3"
                  "rsync"
                  ;; tools for EXWM
                  "gtk+:bin" ;; provides gtk-launch required for counsel-linux-app
                  "brightnessctl"
                  "scrot"
                  "pasystray"
                  "dunst"
                  "network-manager-applet"
                  "emacs-pulseaudio-control"
                  "emacs-windower"
                  "emacs-ace-window"
                  "emacs-vterm"
                  "cmake"
                  "libtool"
                  "libvterm"
                  "gcc-toolchain"
                  "pavucontrol" ;; provides pactl for pulseaudio-control
                  "playerctl"
                  "blueman"
                  "redshift"
                  "lxqt-powermanagement"
                  "emacs-pdf-tools" ;; for pdf-tools
                  "ispell"   ;; for flyspell
                  "graphviz" ;; for org-roam
                  ;; tools for Guix hacking
                  "guile-picture-language"
                  "pandoc"
                  "xeyes"
                  "glib:bin"
                  "ffmpeg"
                  "exercism"
                  ;; git-annex removed: ghc-feed (haskell dep) broken by xml-conduit update in guix
                  ;; helm-kubernetes consolidated to Nix HM workstation aspect
                  "qbittorrent"
                  "distrobox"
		  "qutebrowser"
		  "dino"
                  "mosh"
                  "poppler"
                  "imagemagick"
                  "tesseract-ocr"
                  ;; Desktop apps (substitutes available from Bordeaux)
                  "telegram-desktop"
                  ;; Provides org.kde.StatusNotifierWatcher so Qt tray apps
                  ;; (Telegram, Synology Drive) actually appear in the GNOME
                  ;; top bar. Without it Telegram launches but its window
                  ;; goes straight to a non-existent tray and is invisible.
                  ;; After install: gnome-extensions enable
                  ;;   appindicatorsupport@rgcjonas.gmail.com
                  ;; then log out / log back in.
                  "gnome-shell-extension-appindicator"
                  "yt-dlp"))
            (list emacs-guix)))


 (services
  (append
   my-rde-services
   (list
    (service home-dbus-service-type)
    (service home-bash-service-type
             (home-bash-configuration
              (bashrc
               (list (local-file "bashrc")
                     (local-file "vterm-bash.sh")))))
     (simple-service
      'ssh-permissions-service
      home-activation-service-type
      #~(begin
          (use-modules (ice-9 ftw))
          (define (chmod-regular-files directory)
            (for-each
             (lambda (entry)
               (unless (member entry '("." ".."))
                 (let ((file (string-append directory "/" entry)))
                   (cond
                    ((symbolic-link? file) #t)
                    ((file-is-directory? file) (chmod-regular-files file))
                    (else (chmod file #o600))))))
             (scandir directory)))
          (let ((ssh-dir (string-append (getenv "HOME") "/.ssh")))
            (when (not (file-exists? ssh-dir))
              (mkdir ssh-dir))
            (chmod ssh-dir #o700)
            (chmod-regular-files ssh-dir))))
     (simple-service
      'nix-github-token-service
      home-activation-service-type
      #~(system*
         "sh"
         "-c"
         "set -eu
secret=dev/github-token
target=\"$HOME/.config/nix/github-access-token.conf\"

if ! command -v gopass >/dev/null 2>&1; then
  exit 0
fi

token=\"$(gopass show -o \"$secret\" 2>/dev/null || true)\"
if [ -z \"$token\" ]; then
  exit 0
fi

install -d -m 700 \"$(dirname \"$target\")\"
tmp=\"$(mktemp \"${target}.XXXXXX\")\"
chmod 600 \"$tmp\"
printf 'access-tokens = github.com=%s\n' \"$token\" > \"$tmp\"
mv \"$tmp\" \"$target\""))
     (service home-gpg-agent-service-type
              (home-gpg-agent-configuration
              (ssh-support? #t)
              (default-cache-ttl 60480000)
              (default-cache-ttl-ssh 60480000)
              (max-cache-ttl 60480000)
              (max-cache-ttl-ssh 60480000)
              ;; Lets ~/.local/bin/gpg-preset-signing push the passphrase into the
              ;; agent at session start (read from gopass), so a signed git commit
              ;; never raises a pinentry dialog during unattended work.
              (extra-content "allow-preset-passphrase\n")
              (pinentry-program
               (file-append pinentry-gnome3 "/bin/pinentry-gnome3"))))

    (simple-service 'custom-profile
                    home-shell-profile-service-type
                    (list (plain-file "profile"
                                      (string-append
                                       "[ -r ~/.nix-profile/etc/profile.d/nix.sh ] && source ~/.nix-profile/etc/profile.d/nix.sh\n"
                                       "# Distrobox: override Guix env vars that break container tooling\n"
                                       "if [ -f /run/.containerenv ]; then\n"
                                       "  export GIT_EXEC_PATH=/usr/lib/git-core\n"
                                       "  export GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt\n"
                                       "  export CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt\n"
                                       "  [ -x /home/linuxbrew/.linuxbrew/bin/brew ] && eval \"$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)\"\n"
                                       "fi"))))

    (simple-service 'autostart-config
                    home-xdg-configuration-files-service-type
                    (list `("autostart/gnome-keyring-ssh.desktop"
                            ,(plain-file "gnome-keyring-ssh.desktop"
                                         "[Desktop Entry]\nType=Application\nName=SSH Key Agent\nX-GNOME-Autostart-enabled=false\n"))
                          `("autostart/com.quexten.Goldwarden.desktop"
                            ,(plain-file "goldwarden-autostart.desktop"
                                         "[Desktop Entry]\nType=Application\nName=com.quexten.Goldwarden\nExec=flatpak run --command=goldwarden_ui_main.py com.quexten.Goldwarden --hidden\nX-Flatpak=com.quexten.Goldwarden\n"))))

    (simple-service 'containers-config
                    home-xdg-configuration-files-service-type
                    (list `("containers/storage.conf"
                            ,(plain-file "containers-storage.conf"
                                         "[storage]\ndriver = \"overlay\"\n"))))

    ;; Headroom token-efficiency proxy (rootless Podman via system profile)
    (service home-oci-service-type
             (for-home
              (oci-configuration
               (runtime 'podman)
               (runtime-cli "/run/current-system/profile/bin/podman"))))
    ;; Pull every OCI image this configuration runs before any container starts,
    ;; retrying while the network comes up.
    ;;
    ;; home-oci-service-type runs `podman run` as the service start and waits
    ;; only a few seconds for the container's PID file. A start that still has to
    ;; pull a missing image outlives that window, and Shepherd does not retry a
    ;; failed start, so the service stays down until someone runs `herd start`.
    ;; Measured on this host:
    ;;   2026-11-26 20:01  headroom: no local image and DNS not yet up at login,
    ;;                     so `--pull newer` died with
    ;;                     "dial tcp: lookup ghcr.io: no such host" and the
    ;;                     gateway stayed down for 24 h.
    ;;   2026-11-27 20:57  signet: no local image and the pull outlived the start
    ;;                     timeout, so Shepherd marked the service failed.
    ;;
    ;; Pulling here makes acquisition idempotent (a present image is reused) and
    ;; tolerant of a late network: ten attempts ~15 s apart, then success anyway,
    ;; so a registry outage delays container start-up instead of disabling the
    ;; container for good. Both containers require this service, so neither ever
    ;; starts against a missing image.
    (simple-service
     'oci-images
     home-shepherd-service-type
     (list
      (shepherd-service
       (provision '(oci-images))
       (documentation
        "Pull the OCI images the containers run, retrying while the network comes up")
       (one-shot? #t)
       (start #~(lambda _
                  (define podman "/run/current-system/profile/bin/podman")
                  (define (pull image)
                    (let loop ((attempt 1))
                      (cond ((zero? (system* podman "pull" "--quiet" image)) #t)
                            ((< attempt 10)
                             (format #t "oci-images: pull of ~a failed, retry ~a/10~%"
                                     image attempt)
                             (sleep 15)
                             (loop (+ attempt 1)))
                            (else
                             (format #t "oci-images: giving up on ~a; the container will try again~%"
                                     image)
                             #t))))
                  ;; Splice the elements into a real list: a bare '#$(oci-images)
                  ;; puts the list itself in operator position and fails with
                  ;; "Wrong type to apply".
                  (for-each pull (list #$@oci-images))
                  #t))
       (stop #~(const #f)))))

    (simple-service 'headroom-proxy
                    home-oci-service-type
                    (oci-extension
                     (volumes
                      (list
                       (oci-volume-configuration (name "headroom-data"))))
                     (containers
                      (list
                       (oci-container-configuration
                        (provision "headroom")
                        (image (gateway-ref "headroom" "image"))
                        (ports (list (gateway-publish-spec "headroom")))
                        (volumes '(("headroom-data" . "/data")))
                        (environment
                         (list
                          "HEADROOM_HOST=0.0.0.0"
                          ;; Newer images refuse a 0.0.0.0 bind without this and exit
                          ;; at start. Safe only because the port is published on
                          ;; loopback; gateway.json carries the reasoning.
                          (string-append "HEADROOM_ALLOW_UNAUTHENTICATED_BIND="
                                         (gateway-ref "headroom" "allowUnauthenticatedBind"))
                          ;; All of headroom's state, and its HuggingFace model
                          ;; cache, on the headroom-data volume. The image runs as
                          ;; root with HOME=/root, so anything else sits in the
                          ;; container layer and resets at each restart
                          ;; (headroomlabs-ai/headroom#4443, den#62), and every
                          ;; start downloads ~350 MB of models before it listens.
                          ;; Same values as modules/M-02877/darwin.nix. The
                          ;; storeUrl and savingsPath keys these lines used to read
                          ;; left gateway.json on 2026-10-23, and gateway-ref
                          ;; stopped `guix home reconfigure` on the missing key.
                          (string-append "HEADROOM_WORKSPACE_DIR="
                                         (gateway-ref "headroom" "workspaceDir"))
                          (string-append "HEADROOM_MEMORY_DB_PATH="
                                         (gateway-ref "headroom" "workspaceDir")
                                         "/memory.db")
                          (string-append "HF_HOME="
                                         (gateway-ref "headroom" "workspaceDir")
                                         "/huggingface")
                          ;; The xet transfer stalled at 0 bytes on 2026-11-01
                          ;; while plain HTTPS downloads moved.
                          "HF_HUB_DISABLE_XET=1"
                          (string-append "HEADROOM_TELEMETRY="
                                         (gateway-ref "headroom" "telemetry"))
                          ;; Was missing here entirely; see the note above.
                          (string-append "HEADROOM_MODE="
                                         (gateway-ref "headroom" "mode"))
                          ;; Load-bearing: the gateway speaks HTTP/2 and recycles
                          ;; connections with a GOAWAY that headroom's pool does not
                          ;; recover from, wedging its single uvicorn worker so even
                          ;; /livez stops answering. See modules/M-02877/darwin.nix.
                          (string-append "HEADROOM_HTTP2="
                                         (gateway-ref "headroom" "http2"))
                          (string-append "ANTHROPIC_TARGET_API_URL="
                                         (gateway-ref "baseUrl")
                                         (gateway-ref "paths" "claude"))))
                        (command
                         (list "--host" "0.0.0.0"
                               "--port" (gateway-port->string
                                         (gateway-ref "headroom" "containerPort"))
                               "--memory"
                               "--learn"))
                        ;; -m matters here even though podman, unlike Apple
                        ;; container, does not cap memory by default: headroom's
                        ;; working set measured ~967 MB with no swap, so an
                        ;; unbounded container just moves the OOM up to the host.
                        ;; See modules/M-02877/darwin.nix for the measurement.
                        ;;
                        ;; --pull newer, not always: podman then runs the local
                        ;; image when the registry cannot be reached. On
                        ;; 2026-10-30 shepherd started headroom at login before
                        ;; the network was up; every `--pull always` run exited
                        ;; 125, and shepherd disabled the service for days.
                        ;;
                        ;; mahakala caps headroom below gateway.json's "memory"
                        ;; (4g, which M-02877 still uses). This host has 16 GB of
                        ;; RAM, and on 2026-11-30 memory pressure swapped out the
                        ;; compositor. 768m of RAM plus 768m of swap, two CPUs,
                        ;; and a low CPU weight keep headroom behind the desktop.
                        ;; See the desktop-cgroups service in guix/system.scm.
                        (extra-arguments
                         (list "--pull" "newer"
                               "--memory" "768m"
                               "--memory-swap" "1536m"
                               "--cpus" "2"
                               "--cpu-shares" "300"
                               ;; podman writes the container's host PID here at
                               ;; once; see (pid-file ...) below.
                               "--pidfile" (oci-container-pid-file "headroom")))
                        ;; home-oci-service-type starts the container and then waits
                        ;; up to 5 s (shepherd's default pid-file timeout) for a pid
                        ;; file that, by default, the container writes inside its
                        ;; own /run. A daemon that takes longer than 5 s to get there
                        ;; is SIGTERMed and the service is left failed -- Shepherd
                        ;; does not retry a failed start. Measured on 2026-11-27:
                        ;;   PID file '/run/signet/signet.pid' did not show up;
                        ;;   terminating process 31410.
                        ;; twice in a row, while the daemon's own log showed it
                        ;; starting normally. `podman run --pidfile' writes the
                        ;; container's host PID immediately, so point both at the
                        ;; same path and the handshake stops racing the daemon.
                        (pid-file (oci-container-pid-file "headroom"))
                        ;; Appended to the requirements home-oci-service-type adds
                        ;; itself; oci-images owns the image pull, so this start
                        ;; never waits on (or fails over) the registry.
                        (requirement '(oci-images))
                        (respawn? #t)
                        (auto-start? #t)
                        (log-file
                         (string-append (getenv "HOME")
                                        "/.local/state/headroom.log")))))))

    ;; Clear signet's single-instance lock before the daemon starts.
    ;;
    ;; The daemon is container PID 1 and writes that PID into
    ;; ~/.agents/.daemon/daemon.lock, which persists on the host through the
    ;; volume mount below. Upstream's staleness check calls kill(pid, 0) and
    ;; returns early on success, never consulting the timestamp it also wrote,
    ;; so a recorded PID of 1 is always "alive" -- every fresh container reads
    ;; the lock, concludes another daemon holds it, and exits 0. With
    ;; respawn? #t that is a silent ~2s restart loop that never trips the
    ;; respawn limit: the only symptoms are Claude Code hook errors ("no
    ;; container with name or ID signet found") and a hot fan. It ran that way
    ;; from 2026-09-15 to 2026-09-20, ~200k container starts, because the
    ;; SIGNET_DAEMON_ENTRYPOINT=0 test noted below left a lock behind; the
    ;; revert fixed the entrypoint but the loop continued for a new reason
    ;; that looks identical from outside. Reported upstream.
    ;;
    ;; Deleting the lock unconditionally is safe only because this container is
    ;; the sole signet daemon on this host (~/.local/bin/signet just podman
    ;; execs into it). If a host-side daemon or the desktop app is ever added,
    ;; make this conditional on the recorded PID being 1.
    (simple-service
     'signet-lock-clean
     home-shepherd-service-type
     (list
      (shepherd-service
       (provision '(signet-lock-clean))
       (documentation "Remove signet's stale single-instance lock")
       (one-shot? #t)
       (start #~(make-system-constructor
                 (string-append
                  #$(file-append (specification->package "coreutils") "/bin/rm")
                  " -f"
                  " " (getenv "HOME") "/.agents/.daemon/daemon.lock"
                  " " (getenv "HOME") "/.agents/.daemon/pid"
                  " " (getenv "HOME") "/.agents/.daemon/lifecycle.json")))
       (stop #~(const #f))
       (auto-start? #t))))

    ;; Signet memory daemon.
    ;;
    ;; Upstream moved the daemon out of the npm package and into a published
    ;; container image (ghcr.io/signet-ai/signet) around 2026-08-03. This
    ;; service manages that image with the same home-oci-service-type base
    ;; declared above for headroom, not distrobox. Two reasons distrobox is
    ;; wrong here: the image's own entrypoint.sh only seeds agent.yaml,
    ;; memories.db, scripts, and skills templates when those files are
    ;; absent, so it is safe against our already-populated ~/.agents
    ;; workspace; and the entrypoint's last line execs the daemon as
    ;; container PID 1, so a plain OCI-managed container delivers the
    ;; Shepherd stop signal straight to the daemon process, matching the
    ;; standard container lifecycle contract that headroom already relies
    ;; on. The prior distrobox-enter design execed a second process into an
    ;; already-running, separately-managed distrobox, so Shepherd's
    ;; make-kill-destructor only killed the host-side distrobox-enter
    ;; wrapper and left the real /app/bin/signet process orphaned inside
    ;; the box on every stop.
    (simple-service 'signet-daemon
                    home-oci-service-type
                    (oci-extension
                     (containers
                      (list
                       (oci-container-configuration
                        (provision "signet")
                        (image signet-image)
                        (ports (list "127.0.0.1:3850:3850"))
                        (volumes (list (cons (string-append (getenv "HOME") "/.agents")
                                             "/data/agents")))
                        ;; Both of these mirror modules/M-02877/darwin.nix, which
                        ;; sets them for its own signet image (pinned separately
                        ;; there, so it may not match this one). Without them the
                        ;; container runs but is not usable from the CLI:
                        ;;
                        ;;   SIGNET_DAEMON_ENTRYPOINT is deliberately NOT set to 0 here,
                        ;;     unlike modules/M-02877/darwin.nix. On the Mac a launchd
                        ;;     script sets it to 0 container-wide and then re-enables it
                        ;;     with `env SIGNET_DAEMON_ENTRYPOINT=1` on the daemon's own
                        ;;     exec line, so the daemon still starts. There is no such
                        ;;     exec line here -- home-oci-service-type just runs the
                        ;;     image entrypoint -- and that entrypoint BRANCHES on this
                        ;;     variable: with 0 it prints CLI help and exits, so the
                        ;;     container restart-looped ("Up Less than a second",
                        ;;     "Workspace found. Run `signet daemon start`"). Tested
                        ;;     2026-09-15 and reverted. For one-off CLI calls pass it
                        ;;     per-invocation instead, which does not affect the daemon:
                        ;;       podman exec -e SIGNET_DAEMON_ENTRYPOINT=0 signet \
                        ;;         /app/bin/signet secret list
                        ;;
                        ;;   HOME -- signet derives a stable secrets machine identity
                        ;;     from HOME, falling back to USER/USERNAME. The image sets
                        ;;     none of the three, so `signet secret put` failed with
                        ;;     "Unable to derive stable secrets machine identity: USER
                        ;;     and USERNAME are unset". Pointing HOME inside the mounted
                        ;;     workspace keeps the identity stable across container
                        ;;     recreation, which matters because secrets.enc is
                        ;;     encrypted against it -- a changing identity makes stored
                        ;;     secrets unreadable.
                        (environment
                         (list
                          "HOME=/data/agents/.container-home"))
                        ;; Appended to the requirements home-oci-service-type
                        ;; adds itself (home-podman-volumes et al), not a
                        ;; replacement for them.
                        ;; oci-images owns the pull for the image this container
                        ;; runs; signet-lock-clean clears the stale PID-1 lock
                        ;; (both appended to the requirements home-oci-service-type
                        ;; adds itself, not a replacement for them).
                        (requirement '(signet-lock-clean oci-images))
                        ;; See the (pid-file ...) note on headroom above: the
                        ;; daemon needs longer than shepherd's 5 s default pid-file
                        ;; timeout to write its own, and a timed-out start is never
                        ;; retried. `podman run --pidfile' writes the container's
                        ;; host PID at once, so the service no longer depends on
                        ;; how fast the daemon gets to its lock.
                        (extra-arguments
                         (list "--pidfile" (oci-container-pid-file "signet")))
                        (pid-file (oci-container-pid-file "signet"))
                        ;; respawn? is for crashes, not for a failed start:
                        ;; Shepherd only respawns a service that started once.
                        ;; Before signet-lock-clean existed, every start read the
                        ;; stale PID-1 lock and exited 0, so respawn? produced the
                        ;; ~2 s restart loop described above -- 18 841 `Starting
                        ;; service signet` lines in ~/.local/state/shepherd/
                        ;; shepherd.log. That loop, not the daemon, was what ran
                        ;; the fan hot and prompted `auto-start? #f` on 2026-11-12
                        ;; for battery while travelling.
                        ;;
                        ;; auto-start? is back on because the loop's cause is
                        ;; fixed and the daemon is load-bearing: Claude Code's
                        ;; session-start/end and prompt hooks call the `signet`
                        ;; shim, which podman-execs into this container, and every
                        ;; one of them failed for the 15 days it was left stopped.
                        ;; It can still be taken down with `herd stop signet` and
                        ;; brought back with `herd start signet`.
                        (respawn? #t)
                        (auto-start? #t)
                        (log-file
                         (string-append (getenv "HOME")
                                        "/.local/state/signet.log")))))))

    ;; Ollama embedding server (Nix package; used by crucible semantic search)
    ;; Bound to loopback only — crucible hardcodes http://localhost:11434.
    (simple-service
     'ollama-daemon
     home-shepherd-service-type
     (list
      (shepherd-service
       (provision '(ollama))
       (documentation "Ollama local inference server (embeddings for crucible)")
       (start #~(make-forkexec-constructor
                 (list (string-append (getenv "HOME") "/.nix-profile/bin/ollama")
                       "serve")
                 #:environment-variables
                 (append (default-environment-variables)
                         (list "OLLAMA_HOST=127.0.0.1:11434"
                               ;; Unload models promptly; this is a laptop.
                               "OLLAMA_KEEP_ALIVE=5m"
                               "OLLAMA_MAX_LOADED_MODELS=1"
                               (string-append "HOME=" (getenv "HOME"))))
                 #:log-file (string-append (getenv "HOME")
                                           "/.local/state/ollama.log")))
       (stop #~(make-kill-destructor))
       (respawn? #t)
       (auto-start? #t))))

    ;; howm periodic sync — the backstop that makes the knowledge base durable.
    ;;
    ;; git-auto-commit-mode only stages the single org file being saved, and only
    ;; while Emacs runs; the repo's post-commit hook only fires on commits that
    ;; already happened. Neither catches a file nothing ever committed, so this
    ;; loop stages the whole repo every 5 minutes and retries pushes that failed
    ;; earlier while offline. See ADR-0006 in the howm repo.
    ;;
    ;; Not a shepherd timer: 1.0.9 has make-timer-constructor, but wiring it
    ;; through Guix Home needs extra module plumbing and breaks more easily on
    ;; upgrade. A sleep loop is dull and hard to get wrong.
    (simple-service
     'howm-sync
     home-shepherd-service-type
     (list
      (shepherd-service
       (provision '(howm-sync))
       (documentation "Periodically commit and push the howm knowledge base")
       (start #~(make-forkexec-constructor
                 (list #$(file-append (specification->package "bash") "/bin/sh")
                       "-c"
                       (string-append
                        "while :; do "
                        (getenv "HOME")
                        "/Downloads/projects/howm/bin/howm-sync"
                        "; sleep 300; done"))
                 #:environment-variables
                 (append (default-environment-variables)
                         (list (string-append "HOME=" (getenv "HOME"))
                               ;; git needs the gpg-agent ssh socket to reach
                               ;; GitHub, and gpg itself to sign commits
                               ;; (commit.gpgsign is true). Neither path is in
                               ;; default-environment-variables.
                               "SSH_AUTH_SOCK=/run/user/1000/gnupg/S.gpg-agent.ssh"
                               (string-append "GNUPGHOME=" (getenv "HOME")
                                              "/.gnupg")
                               (string-append "PATH="
                                              (getenv "HOME") "/.nix-profile/bin:"
                                              (getenv "HOME") "/.guix-home/profile/bin:"
                                              "/run/current-system/profile/bin")))
                 #:log-file (string-append (getenv "HOME")
                                           "/.local/state/howm-sync-service.log")))
       (stop #~(make-kill-destructor))
       (respawn? #t)
       (auto-start? #t))))

    ;; Daily pull of every image in oci-containers; restarts a running
    ;; container's service when its image changed, snapshotting signet's memory
    ;; first. A sleep loop for the same reason as howm-sync above; the script
    ;; explains why it checks a stamp file instead of sleeping a whole day.
    (simple-service
     'container-updater
     home-shepherd-service-type
     (list
      (shepherd-service
       (provision '(container-updater))
       (documentation "Keep the OCI containers on their latest images")
       (start #~(make-forkexec-constructor
                 (list #$(file-append (specification->package "bash") "/bin/sh")
                       #$(local-file "container-updater.sh")
                       #$@(apply append oci-containers))
                 #:environment-variables
                 (append (default-environment-variables)
                         (list (string-append "HOME=" (getenv "HOME"))
                               ;; rootless podman and herd both find their
                               ;; sockets under XDG_RUNTIME_DIR.
                               "XDG_RUNTIME_DIR=/run/user/1000"
                               (string-append "PATH="
                                              (getenv "HOME") "/.guix-home/profile/bin:"
                                              "/run/current-system/profile/bin")))
                 #:log-file (string-append (getenv "HOME")
                                           "/.local/state/container-updater.log")))
       (stop #~(make-kill-destructor))
       (respawn? #t)
       (auto-start? #t))))

    ;; Transfer monitor for the phone-backup migration (added 2026-11-30).
    ;;
    ;; Why: on 2026-11-30 sixteen vault lanes died at 18:48 with
    ;; "Timeout, server ... not responding" and nothing noticed for 3 h 15 min.
    ;; A dud process and a live-but-frozen one look identical from outside, so
    ;; monitor.py samples the remote byte count, checks the lane count, and
    ;; restarts only the job that is actually broken; agent-monitor.sh adds a
    ;; headless cheap-model pass when those rules report trouble. Both are
    ;; idempotent (uploads resume by size, publish_vault_tar.sh only starts
    ;; lanes whose flock is free), so a respawn never duplicates work.
    (simple-service
     'transfer-monitor
     home-shepherd-service-type
     (list
      (shepherd-service
       (provision '(transfer-monitor))
       (documentation "Watch the phone-backup transfers and restart stalled jobs")
       (start #~(make-forkexec-constructor
                 (list #$(file-append (specification->package "bash") "/bin/sh")
                       "-c"
                       "cd \"$HOME/phone-backup-20261128\" && exec ./monitor.sh")
                 #:environment-variables
                 (append (default-environment-variables)
                         (list (string-append "HOME=" (getenv "HOME"))
                               "XDG_RUNTIME_DIR=/run/user/1000"
                               "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus"
                               (string-append "PATH="
                                              (getenv "HOME") "/.nix-profile/bin:"
                                              (getenv "HOME") "/.guix-home/profile/bin:"
                                              "/run/current-system/profile/bin")))
                 #:log-file (string-append (getenv "HOME")
                                           "/.local/state/transfer-monitor.log")))
       (stop #~(make-kill-destructor))
       (respawn? #t)
       (auto-start? #t))
      (shepherd-service
       (provision '(transfer-agent-monitor))
       (documentation "Judgment layer: a headless agent diagnoses transfer trouble")
       (start #~(make-forkexec-constructor
                 (list #$(file-append (specification->package "bash") "/bin/sh")
                       "-c"
                       "cd \"$HOME/phone-backup-20261128\" && exec ./agent-monitor.sh --watch")
                 #:environment-variables
                 (append (default-environment-variables)
                         (list (string-append "HOME=" (getenv "HOME"))
                               "XDG_RUNTIME_DIR=/run/user/1000"
                               "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus"
                               (string-append "PATH="
                                              (getenv "HOME") "/.nix-profile/bin:"
                                              (getenv "HOME") "/.guix-home/profile/bin:"
                                              "/run/current-system/profile/bin")))
                 #:log-file (string-append (getenv "HOME")
                                           "/.local/state/transfer-agent-monitor.log")))
       (stop #~(make-kill-destructor))
       (respawn? #t)
       (auto-start? #t))))

    ;; Guix channels — single source of truth in this repo
    (simple-service 'guix-channels
                    home-xdg-configuration-files-service-type
                    (list `("guix/channels.scm"
                            ,(local-file "channels.scm"))))

    (service home-xdg-user-directories-service-type
             (home-xdg-user-directories-configuration
              (desktop "$HOME/Desktop")
              (download "$HOME/Downloads")
              (templates "$HOME/Templates")
              (publicshare "$HOME/Public")
              (documents "$HOME/Documents")
              (music "$HOME/Music")
              (pictures "$HOME/Pictures")
              (videos "$HOME/Videos")))

     ;; Substituters and keys are in system.scm (nix-service-type extra-config).
     ;; experimental-features must also be in user nix.conf for unprivileged nix commands.
     ;; GitHub API tokens are materialized from gopass during activation, then
     ;; included from a mode-0600 fragment so the secret never enters the store.
     (simple-service 'nix-config
                     home-xdg-configuration-files-service-type
                     (list `("nix/nix.conf"
                             ,(plain-file "nix.conf"
                                          "experimental-features = nix-command flakes
download-buffer-size = 536870912
!include /home/worldofgeese/.config/nix/github-access-token.conf
"))))

    (service home-xdg-mime-applications-service-type
             (home-xdg-mime-applications-configuration
              (default
               '((x-scheme-handler/http . app.zen_browser.zen.desktop)
                 (x-scheme-handler/https . app.zen_browser.zen.desktop)
                 (x-scheme-handler/about . app.zen_browser.zen.desktop)
                  (x-scheme-handler/unknown . app.zen_browser.zen.desktop)
                  (text/html . app.zen_browser.zen.desktop)
                  (application/xhtml+xml . app.zen_browser.zen.desktop)
                  (devpod . DevPod-handler.desktop)
                  (video/quicktime . org.videolan.VLC.desktop)
                  (image/jpeg . org.gnome.Loupe.desktop)
                  (image/png . org.gnome.Loupe.desktop)
                  (image/gif . org.gnome.Loupe.desktop)
                  (image/webp . org.gnome.Loupe.desktop)
                  (image/tiff . org.gnome.Loupe.desktop)
                  (image/x-tga . org.gnome.Loupe.desktop)
                  (image/vnd-ms.dds . org.gnome.Loupe.desktop)
                  (image/x-dds . org.gnome.Loupe.desktop)
                  (image/bmp . org.gnome.Loupe.desktop)
                  (image/vnd.microsoft.icon . org.gnome.Loupe.desktop)
                  (image/vnd.radiance . org.gnome.Loupe.desktop)
                  (image/x-exr . org.gnome.Loupe.desktop)
                  (image/x-portable-bitmap . org.gnome.Loupe.desktop)
                  (image/x-portable-graymap . org.gnome.Loupe.desktop)
                  (image/x-portable-pixmap . org.gnome.Loupe.desktop)
                  (image/x-portable-anymap . org.gnome.Loupe.desktop)
                  (image/x-qoi . org.gnome.Loupe.desktop)
                  (image/qoi . org.gnome.Loupe.desktop)
                  (image/svg+xml . org.gnome.Loupe.desktop)
                  (image/svg+xml-compressed . org.gnome.Loupe.desktop)
                  (image/avif . org.gnome.Loupe.desktop)
                  (image/heic . org.gnome.Loupe.desktop)
                  (image/jxl . org.gnome.Loupe.desktop)
                  ;; Folio, Omarchy's file manager, opens folders. Home
                  ;; Manager installs it (modules/omarchy.nix). Nautilus
                  ;; stays installed as the fallback on SUPER+ALT+SHIFT+F.
                  (inode/directory . folio.desktop)))
               (added
                '((text/plain . drracket.desktop)
                  (video/x-msvideo . io.github.celluloid_player.Celluloid.desktop)
                  (video/mp4 . org.videolan.VLC.desktop)
                  (text/markdown . org.gnome.TextEditor.desktop)
                  (image/png . org.gnome.Loupe.desktop)
                  (image/jpeg . org.gnome.Loupe.desktop)
                  (video/x-matroska . mpv.desktop)
                  (video/quicktime . org.videolan.VLC.desktop)))))

    (service home-mpv-service-type
             (make-home-mpv-configuration
              #:extra-config
              (string-append
               "profile=gpu-hq\n"
               "gpu-api=vulkan\n"
               "hwdec=vaapi\n"
               "force-window=yes\n"
               "ytdl-format=bestvideo+bestaudio\n")))

    ;; fontconfig keys each directory cache on that directory's mtime, and Guix
    ;; store directories are all mtime 1970-01-01.  A new home generation swaps
    ;; the symlink behind ~/.guix-home/profile/share/fonts to a different store
    ;; path carrying the same epoch mtime, so fontconfig concludes the cache is
    ;; still valid and keeps the old one -- which names font files the new
    ;; generation no longer ships.  Measured 2026-11-24: fc-match sans-serif
    ;; answered ~/.guix-home/profile/share/fonts/truetype/NotoSans[wdth,wght].ttf,
    ;; a file that did not exist, and every Chromium window then rendered zero
    ;; glyphs -- no error, no tofu, just missing text, while shapes and images
    ;; painted normally.  `fc-cache -f' forces the rescan regardless of mtime
    ;; (verified on a reproduction with the directory mtime pinned to epoch).
    ;; Reconfigure is exactly the moment the font set changes, so invalidation
    ;; belongs here rather than in a session-startup script, which would only
    ;; repair the next login.
    (simple-service 'fontconfig-cache-reset
                    home-activation-service-type
                    #~(let ((conf (string-append (getenv "HOME")
                                                 "/.config/fontconfig/fonts.conf")))
                        (if (file-exists? conf)
                            (begin
                              (setenv "FONTCONFIG_FILE" conf)
                              (system* #$(file-append (specification->package "fontconfig")
                                                      "/bin/fc-cache")
                                       "-f"))
                            (format (current-error-port)
                                    "fontconfig-cache-reset: ~a not found, skipped~%"
                                    conf))))

    (simple-service 'extended-fontconfig
                    home-fontconfig-service-type
                    (list
                     ;; Additional font directories
                     "~/.nix-profile/share/fonts"
                     "~/.local/share/fonts"

                     ;; Include system fontconfig conf.d for base rendering rules
                     '(include "/run/current-system/profile/etc/fonts/conf.d")

                     ;; Cache directory.  Only the user-writable one: the
                     ;; second entry used to be "/var/cache/fontconfig", which
                     ;; is mode 1777 and root-owned, so anything root ever wrote
                     ;; there would be stale permanently (see the cache-reset
                     ;; activation below -- staleness is not self-healing here)
                     ;; and un-clearable by the user.  It had never been
                     ;; populated when this was written on 2026-11-24, so
                     ;; dropping it loses nothing.
                     '(cachedir "~/.cache/fontconfig")

                     ;; === Rendering settings (ArchWiki "Hinted fonts" consensus) ===
                     ;; Enable antialiasing
                     '(match (@ (target "font"))
                             (edit (@ (mode "assign") (name "antialias"))
                                   (bool "true")))
                     ;; Disable embedded bitmaps (prevents pixelated fallbacks)
                     '(match (@ (target "font"))
                             (edit (@ (mode "assign") (name "embeddedbitmap"))
                                   (bool "false")))
                     ;; Enable hinting
                     '(match (@ (target "font"))
                             (edit (@ (mode "assign") (name "hinting"))
                                   (bool "true")))
                     ;; Slight hinting (best balance of shape retention vs crispness)
                     '(match (@ (target "font"))
                             (edit (@ (mode "assign") (name "hintstyle"))
                                   (const "hintslight")))
                     ;; LCD filter for subpixel rendering
                     '(match (@ (target "font"))
                             (edit (@ (mode "assign") (name "lcdfilter"))
                                   (const "lcddefault")))
                     ;; Subpixel layout (RGB is most common)
                     '(match (@ (target "font"))
                             (edit (@ (mode "assign") (name "rgba"))
                                   (const "rgb")))

                     ;; === Re-enable embedded bitmaps for emoji ===
                     '(match (@ (target "font"))
                             (test (@ (qual "any") (name "family"))
                                   (string "Noto Emoji"))
                             (edit (@ (name "embeddedbitmap"))
                                   (bool "true")))

                     ;; === Hard-assign generic families (Omarchy style) ===
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "sans-serif"))
                             (edit (@ (name "family") (mode "assign") (binding "strong"))
                                   (string "Inter Variable")))
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "serif"))
                             (edit (@ (name "family") (mode "assign") (binding "strong"))
                                   (string "Noto Serif")))
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "monospace"))
                             (edit (@ (name "family") (mode "assign") (binding "strong"))
                                   (string "JetBrains Mono")))

                     ;; === Map web/CSS font names to local equivalents ===
                     '(alias
                       (family "system-ui")
                       (prefer (family "Inter Variable")))
                     '(alias
                       (family "ui-monospace")
                       (default (family "monospace")))
                     '(alias
                       (family "-apple-system")
                       (prefer (family "Inter Variable")))
                     '(alias
                       (family "BlinkMacSystemFont")
                       (prefer (family "Inter Variable")))

                     ;; === Emoji fallback for all generic families ===
                     '(alias
                       (family "sans-serif")
                       (accept (family "Noto Emoji")))
                     '(alias
                       (family "serif")
                       (accept (family "Noto Emoji")))
                     '(alias
                       (family "monospace")
                       (accept (family "Noto Emoji")))

                     ;; === Alias fixups (common misspellings) ===
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "mono"))
                             (edit (@ (name "family") (mode "assign") (binding "same"))
                                   (string "monospace")))
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "sans serif"))
                             (edit (@ (name "family") (mode "assign") (binding "same"))
                                   (string "sans-serif")))
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "sans"))
                             (edit (@ (name "family") (mode "assign") (binding "same"))
                                   (string "sans-serif")))
                     '(match (@ (target "pattern"))
                             (test (@ (qual "any") (name "family"))
                                   (string "system ui"))
                             (edit (@ (name "family") (mode "assign") (binding "same"))
                                   (string "system-ui")))))

    (simple-service 'additional-env-vars-service
                    home-environment-variables-service-type
                    `(                      ("PATH" . "$HOME/.nix-profile/bin:$HOME/.local/bin:$HOME/.krew/bin:$PATH")
                      ("XDG_DATA_DIRS" . "$XDG_DATA_DIRS:/var/lib/flatpak/exports/share:$HOME/.local/share/flatpak/exports/share:$HOME/.nix-profile/share:$HOME/.local/share/fonts")
                      ("FONTCONFIG_FILE" . "$HOME/.config/fontconfig/fonts.conf")
                      ;; Fix blurry small text in Chromium/Electron apps on dark backgrounds
                      ("FREETYPE_PROPERTIES" . "cff:no-stem-darkening=0 autofitter:no-stem-darkening=0")
                      ;; Plain emacs, not emacsclient: Doom runs on Neomacs, whose v0.0.20
                      ;; daemon cannot open GUI client frames (modules/doom-emacs.nix).
                      ("VISUAL" . "emacs")
                      ("BROWSER" . "flatpak run app.zen_browser.zen")
                      ("_JAVA_AWT_WM_NONREPARENTING" . "1")
                      ("MOZ_USE_XINPUT2" . "1")
                      ("npm_config_prefix" . "$HOME/.local")
                      ("EDITOR" . "emacs")
                      ;; Force Qt apps to use native Wayland — fixes Telegram EGL mismatch
                      ("QT_QPA_PLATFORM" . "wayland")
                      ;; Node's Happy Eyeballs gives each address 250 ms. If the RTT is
                      ;; longer (a saturated uplink), connects to dual-stack hosts such as
                      ;; opencode.ai fail with ETIMEDOUT. The billion-context acp-proxy then
                      ;; opens its circuit, and pi agents on that provider stall. On
                      ;; 2026-11-30 `node -e fetch(...)` failed 3/3 with ETIMEDOUT, and with
                      ;; this flag it returned 200. A value that is already set is kept.
                      ;; Upstream: https://github.com/ranxianglei/billion-context/issues/8065
                      ("NODE_OPTIONS" . "${NODE_OPTIONS:+$NODE_OPTIONS }--network-family-autoselection-attempt-timeout=2000")))))))
