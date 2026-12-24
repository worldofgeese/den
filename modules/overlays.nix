{
  inputs,
  den,
  ...
}: {
  den.aspects.devtools.homeManager = {pkgs, ...}: {
    nixpkgs.overlays = [
      (final: prev: {
        devenv = inputs.devenv.packages.${pkgs.stdenv.hostPlatform.system}.devenv;
      })
      (final: prev: {
        # The M-02877 `personal` secretspec alias (modules/shared-devtools.nix)
        # is an age file with two post-quantum recipients. SecretSpec's Rust age
        # library handles both only through plugins found on PATH, so every
        # secretspec caller needs them, including contexts with a minimal PATH
        # such as agent key helpers:
        #   - age-plugin-pq, from nixpkgs' age, for the backup key
        #   - age-plugin-se, from Homebrew, for the Secure Enclave key. nixpkgs
        #     builds it with Swift 5 and so without post-quantum support
        #     ("Post-quantum not supported in this build"). Upstream needs Swift
        #     6.2 and the macOS 26 SDK, which Homebrew's Xcode-built bottle has.
        #     See modules/M-02877/secretspec-se.nix.
        # Both paths are suffixed, so they never shadow anything already on PATH.
        secretspec = final.symlinkJoin {
          name = "secretspec-${prev.secretspec.version}";
          inherit (prev.secretspec) version meta;
          paths = [prev.secretspec];
          nativeBuildInputs = [final.makeWrapper];
          postBuild = ''
            wrapProgram $out/bin/secretspec --suffix PATH : ${final.age}/bin${final.lib.optionalString final.stdenv.hostPlatform.isDarwin ":/opt/homebrew/opt/age-plugin-se/bin"}
          '';
        };
      })
      (final: prev: {
        # Upstream ships packages.default as of DecapodLabs/decapod#1169, so the
        # version and both hashes now come from flake.lock. This previously was a
        # buildRustPackage here, which meant scripts/update-rust-tools.sh had to
        # re-derive the crate hash and discover cargoHash by building with a fake
        # one and scraping the mismatch out of stderr on every release.
        #
        # 0.200.0 added a git dependency (memoria-core 0.2.0) to Cargo.lock but
        # upstream's flake has no importCargoLock outputHash for it, so its
        # packages.default fails to evaluate. Build the same package here with
        # the missing outputHash. Upstream fixed the root cause on master via
        # DecapodLabs/decapod#2692 (memoria-core crates.io pin), released in
        # 0.201.0. The local build is used only while the locked Cargo.lock
        # still has the git dependency, so the nightly bump to a fixed release
        # evaluates with upstream's package (the bump of 2026-12-24 failed
        # with "A hash was specified for memoria-core-0.2.0, but there is no
        # corresponding git dependency"). Remove the local build after that
        # bump merges.
        decapod = let
          decapodSrc = inputs.decapod;
          needsLocalBuild =
            final.lib.hasInfix
            "source = \"git+https://github.com/DecapodLabs/memoria.git"
            (builtins.readFile "${decapodSrc}/Cargo.lock");
          decapodPkgs = import inputs.nixpkgs {
            system = final.stdenv.hostPlatform.system;
            overlays = [inputs.rust-overlay.overlays.default];
          };
          cargoToml = builtins.fromTOML (builtins.readFile "${decapodSrc}/Cargo.toml");
          buildToolchain = decapodPkgs.rust-bin.fromRustupToolchainFile "${decapodSrc}/rust-toolchain.toml";
          buildRustPlatform = decapodPkgs.makeRustPlatform {
            cargo = buildToolchain;
            rustc = buildToolchain;
          };
        in
          if !needsLocalBuild
          then inputs.decapod.packages.${final.stdenv.hostPlatform.system}.default
          else
            buildRustPlatform.buildRustPackage {
              pname = cargoToml.package.name;
              inherit (cargoToml.package) version;
              src = decapodSrc;
              cargoLock = {
                lockFile = "${decapodSrc}/Cargo.lock";
                outputHashes = {
                  "memoria-core-0.2.0" = "sha256-Dmn+ZWgRB0NW/l8IYEUsc3ATbB8r2kZjJSf91YAGtzg=";
                };
              };
              preBuild = ''
                export RUSTFLAGS="--remap-path-prefix=$NIX_BUILD_TOP=/build''${RUSTFLAGS:+ $RUSTFLAGS}"
              '';
              nativeBuildInputs = [decapodPkgs.makeWrapper];
              postInstall = ''
                wrapProgram $out/bin/decapod \
                  --prefix LD_LIBRARY_PATH : ${decapodPkgs.lib.makeLibraryPath [decapodPkgs.sqlite]}
              '';
              doCheck = false;
              meta = {
                inherit (cargoToml.package) description homepage;
                license = decapodPkgs.lib.licenses.mit;
                mainProgram = "decapod";
              };
            };

        agent-token-dashboard = final.buildGoModule {
          pname = "agent-token-dashboard";
          version = "0-unstable-2026-06-19";

          src = final.fetchFromGitHub {
            owner = "LEGO";
            repo = "agent-token-dashboard";
            rev = "d8324ea0daaaa55aca805daf561801abb59b0618";
            hash = "sha256-QAohsCSt/3wOtiL9YpXMxy6InFTHmy3YtEr4wtUY1DM=";
          };

          vendorHash = "sha256-Bo4gPp5QzAs29QDE7ahsnSfq9ZLUbM+/ImZ0jAawBnE=";
          env.CGO_ENABLED = "1";
          doCheck = false;

          patches = [];
          postPatch = ''
            substituteInPlace go.mod --replace-warn "go 1.26.4" "go 1.26.3"
          '';

          overrideModAttrs = _: {
            postPatch = ''
              substituteInPlace go.mod --replace-warn "go 1.26.4" "go 1.26.3"
            '';
          };

          meta = {
            description = "Single-binary dashboard for AI agent token usage";
            homepage = "https://github.com/LEGO/agent-token-dashboard";
            mainProgram = "ai-dashboard";
          };
        };
      })
      (final: prev: {
        # atuin's checks fail in the Nix build sandbox on both platforms, so
        # skip them. On Darwin, 18.23.0's PTY end-to-end suites
        # (tests/e2e_capture.rs, tests/e2e_pty.rs) time out: the shell never
        # draws the expected screen ("captured: []"). On Linux, 18.26.0's
        # tests/e2e_ai_resume_picker.rs fails 2 of 25 bash-preexec cases, and
        # its stats tests need a tz database (`failed to find time zone
        # America/Santiago`). That broke mahakala's Home Manager switch on
        # 2026-12-11. Drop this once nixpkgs builds atuin with checks again.
        atuin = prev.atuin.overrideAttrs {
          doCheck = false;
        };
      })
      (final: prev: {
        # Go's cmd/go rejects cgo archives that carry LTO bitcode sections, and
        # tantivy-go's staticlib inherits `.llvmbc` from the toolchain's
        # prebuilt std, so anytype-heart fails to build with
        # `disallowed LTO section ".llvmbc" in #cgo LDFLAGS`. Passing
        # `-C embed-bitcode=no` does not remove the sections; stripping them
        # from the copied archive does. Drop this once nixpkgs or upstream
        # tantivy-go ships bitcode-free archives. Part of home-manager-l1xs.
        anytype-heart = prev.anytype-heart.overrideAttrs (o: {
          nativeBuildInputs = (o.nativeBuildInputs or []) ++ [prev.binutils];
          preBuild =
            (o.preBuild or "")
            + ''
              for lib in deps/libs/*/libtantivy_go.a; do
                chmod u+w "$lib"
                objcopy --remove-section=.llvmbc --remove-section=.llvmcmd "$lib"
              done
            '';
        });
      })
    ];
    nixpkgs.config.allowUnfree = true;
  };
}
