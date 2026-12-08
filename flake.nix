{
  description = "Den mono-repo: unified Nix infrastructure for all hosts";

  # No nixConfig: a flake's substituters apply only after a per-value trust
  # prompt, and a host that declines prints two warnings on every nix command.
  # Each host declares its own caches instead: M-02877 in
  # modules/M-02877/darwin.nix, mahakala's Home Manager switch in the
  # deploy-mahakala-hm-only recipe (nixarchy and Hyprland are Linux-only).

  inputs = {
    den.url = "github:denful/den";
    flake-parts.url = "github:hercules-ci/flake-parts";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Upstream ships packages.default since DecapodLabs/decapod#1169, so the
    # version and hashes come from flake.lock instead of being re-derived by
    # scripts/update-rust-tools.sh on every release. Since 0.136.3, upstream CI
    # also publishes that package to decapod.cachix.org on release merges
    # (DecapodLabs/decapod#1600; modules/M-02877/darwin.nix trusts the cache).
    # The URL pins a release tag (like pr-reviewer below): the cache only
    # carries release revisions, so a floating `nix flake update` can land on a
    # master revision whose crate hash upstream has not verified — that exact
    # failure broke the 2026-11-19 lock bump (decapod-0.148.3, stale cargoHash,
    # build fell back to source and failed). Pin releases; bump deliberately.
    # Deliberately WITHOUT `follows`: den's nixpkgs or rust-overlay would make a
    # different derivation from the cached one, and every bump would compile
    # Decapod again (measured on 2026-11-10 with 0.136.3). So upstream's
    # nixpkgs pin is a second nixpkgs tree in the lock. When upstream moves
    # that pin, M-02877 fetches the new tree once to evaluate the package
    # (about 8.5 minutes under Defender; ARCHITECTURE.md).
    decapod.url = "github:DecapodLabs/decapod/v0.164.0";
    # The daemon that reviews our pull requests; its flake exposes
    # packages.default. The URL pins a release tag, so den keeps pinning
    # releases and flake.lock pins the revision and every hash.
    pr-reviewer = {
      url = "github:worldofgeese/pr-reviewer/v0.2.8";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # One rust-overlay for every input that wants one. A transitive pin only
    # moves when its parent's own lock does, so decapod's copy sat on a
    # revision that still used the deprecated stdenv.isDarwin and warned on
    # every darwin evaluation. As a root input `nix flake update` moves it.
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Coding-agent binaries share one tested runtime closure across Darwin and
    # Guix System. Keep upstream's nixpkgs input for cache compatibility.
    llm-agents.url = "github:numtide/llm-agents.nix";
    import-tree.url = "github:vic/import-tree";
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    devenv = {
      url = "github:cachix/devenv";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    forgesync = {
      url = "github:lukaswrz/forgesync";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    helium = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # ewm-core depends on the libdisplay-info-sys crate, whose build script
    # required libdisplay-info 0.3.x. nixpkgs bumped the default to 0.4.0 on
    # 2026-08-04 and added a `libdisplay-info_0_3` alias for exactly this
    # back-compat case (dropping the old `libdisplay-info_0_2` alias, which
    # was unused). Root nixpkgs now satisfies ewm's `inherit (pkgs)
    # libdisplay-info_0_3` directly, so the separate nixpkgs-ewm pin used to
    # work around the pre-alias nixpkgs is no longer needed.
    ewm = {
      url = "github:ezemtsov/ewm";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Use nix-on-droid's own tested nixpkgs + home-manager versions.
    # See: https://github.com/nix-community/nix-on-droid/issues/495
    # Remove these pins once nix-on-droid merges PR #529 (proot-termux update)
    nixpkgs-nod.url = "github:NixOS/nixpkgs/5d874ac46894c896119bce68e758e9e80bdb28f1";
    home-manager-nod = {
      url = "github:nix-community/home-manager/4de84265d7ec7634a69ba75028696d74de9a44a7";
      inputs.nixpkgs.follows = "nixpkgs-nod";
    };
    nix-on-droid = {
      url = "github:nix-community/nix-on-droid/release-24.05";
      inputs.nixpkgs.follows = "nixpkgs-nod";
      inputs.home-manager.follows = "home-manager-nod";
    };
    nix-doom-emacs-unstraightened = {
      url = "github:marienz/nix-doom-emacs-unstraightened";
      inputs.nixpkgs.follows = "";
    };
    # Neomacs (Rust/GPU Emacs) for Doom on mahakala. No follows: its own pins
    # are what eval-exec.cachix.org and nix-wpe-webkit.cachix.org hold (the
    # cache is published per release tag only, so pin a tag), and a
    # cache miss means building WPE WebKit and the Rust tree locally.
    neomacs.url = "github:eval-exec/neomacs/v0.0.21";
    # Omarchy vendored for Nix. Only homeManagerModules.nixarchy is used:
    # nixosModules.nixarchy is unusable on Guix System, which has no
    # services.displayManager, security.pam.services or programs.hyprland --
    # the session entry and the lock-screen PAM stack are ported by hand in
    # guix/system.scm instead.
    #
    # nixpkgs deliberately NOT followed. The module's `package` option defaults
    # to `(pkgs.extend nixarchy.overlays.default).omarchy`, i.e. it builds
    # against THIS flake's nixpkgs already; the input's own nixpkgs is what its
    # binary cache is keyed on, and overriding it would mean building Hyprland
    # and ~80 dependencies from source.
    nixarchy.url = "github:olafkfreund/nixarchy";
    # A second pin of nixarchy. It exists only for Folio, Omarchy's file
    # manager (packages.x86_64-linux.folio), which the `nixarchy` pin does
    # not have yet. Delete it when the `nixarchy` pin is bumped past
    # pkgs/apps/folio.nix, and use inputs.nixarchy instead.
    #
    # nixpkgs IS followed here, unlike the `nixarchy` input. No binary cache
    # that this machine uses holds Folio, so Folio builds locally in both
    # cases. With its own nixpkgs, the build fetched 471 MiB of a second Qt 6
    # stack. With this flake's nixpkgs, the build fetched 65 MiB and the
    # runtime closure shares Qt with the rest of the profile.
    nixarchy-folio = {
      url = "github:olafkfreund/nixarchy";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Package set for Python 3.15, the latest CPython. The main nixpkgs pin
    # fails to bootstrap python315Packages (flit-core trips over argparse's
    # new `color` argument); nixpkgs-unstable has the fix. Only the Python
    # 3.15 consumers in modules/shared-devtools.nix use it, so the rest of the
    # system stays on the main pin and its binary cache. Drop it once the main
    # pin builds python315Packages.
    nixpkgs-python315.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # Sources for crucible-llm, built for Python 3.15 in
    # modules/_pkgs/crucible-llm.nix. Crucible tracks upstream main, so
    # `nix flake update` moves it.
    crucible-src = {
      url = "github:jkitchin/crucible";
      flake = false;
    };
    # libsql 0.1.11, the latest release, cannot build for 3.15: its PyO3 0.25
    # stops at 3.14, and PyPI has no cp315 wheels. This pins the head of
    # tursodatabase/libsql-python#112, which moves to PyO3 0.29. The code comes
    # from that PR author's fork (j03-dev), not from tursodatabase, and has not
    # been through a tursodatabase release. Point it back at
    # tursodatabase/libsql-python once a release includes that change, and
    # review the diff from this rev when repointing.
    libsql-python-src = {
      url = "github:j03-dev/libsql-python/a524d79b938b394ecf405f5958157e4bd55b3f85";
      flake = false;
    };
    # Superlogical Rex terminal multiplexer (replaces herdr and herdr-core).
    # Tracks upstream stable so `nix flake update` keeps Rex current.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake {inherit inputs;}
    (inputs.import-tree ./modules);
}
