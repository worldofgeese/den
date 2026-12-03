# Shared Chromium / Electron Wayland + Intel UHD 620 hardware acceleration
# tuning for mahakala. Plain Nix helper (underscore-prefixed so import-tree
# does not treat it as a flake-parts module).
rec {
  # Session-wide defaults sourced by guix/omarchy-session.sh and guix/bashrc
  # via Home Manager's hm-session-vars.sh, and also applied with --set-default
  # by wrapApp so direct launches outside a login shell still pick them up.
  sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD";
    LIBVA_DRIVERS_PATH = "/run/opengl-driver/lib/dri";
    NIXOS_OZONE_WL = "1";
  };

  # Included in every --enable-features list. Chromium only honors the last
  # --enable-features flag on the command line, so keeping
  # WaylandWindowDecorations here preserves upstream Wayland decorations even
  # when an upstream wrapper (such as chatgpt) prepends its own flag.
  baseFeatures = [
    "WaylandWindowDecorations"
    "AcceleratedVideoDecodeLinuxGL"
    "AcceleratedVideoDecodeLinuxZeroCopyGL"
    "AcceleratedVideoEncoder"
  ];

  # Build the Chromium/Electron CLI flag list for Intel UHD 620 on Wayland.
  mkFlags = {
    lib,
    extraFeatures ? [],
    extraFlags ? [],
    wayland ? false,
  }:
    [
      "--ignore-gpu-blocklist"
      "--enable-gpu-rasterization"
      "--enable-zero-copy"
      "--enable-native-gpu-memory-buffers"
      "--enable-gpu-memory-buffer-video-frames"
      "--enable-smooth-scrolling"
      "--enable-features=${lib.concatStringsSep "," (baseFeatures ++ extraFeatures)}"
    ]
    ++ lib.optionals wayland [
      "--ozone-platform-hint=auto"
      "--enable-wayland-ime=true"
    ]
    ++ extraFlags;

  # Lightweight symlinkJoin wrapper for any Chromium/Electron package: applies
  # Intel VA-API + Wayland env defaults and GPU/VA-API flags without rebuilding
  # the upstream derivation.
  wrapApp = {
    pkgs,
    pkg,
    bin ? pkg.meta.mainProgram or pkg.pname,
    extraFeatures ? [],
    extraFlags ? [],
    wayland ? true,
  }: let
    lib = pkgs.lib;
    flags = mkFlags {inherit lib extraFeatures extraFlags wayland;};
    envArgs = lib.concatStringsSep " " (
      lib.mapAttrsToList
      (name: value: "--set-default ${lib.escapeShellArg name} ${lib.escapeShellArg value}")
      sessionVariables
    );
    flagArgs = lib.concatMapStringsSep " " (f: "--add-flags ${lib.escapeShellArg f}") flags;
  in
    pkgs.symlinkJoin {
      name = "${pkg.pname or pkg.name}-perf-${pkg.version or "0"}";
      paths = [pkg];
      nativeBuildInputs = [pkgs.makeWrapper];
      postBuild = ''
        rm "$out/bin/${bin}"
        makeWrapper "${pkg}/bin/${bin}" "$out/bin/${bin}" \
          ${envArgs} \
          ${flagArgs}
      '';
      meta = pkg.meta or {};
    };
}
