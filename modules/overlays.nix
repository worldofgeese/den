{
  inputs,
  den,
  ...
}: {
  den.aspects.devtools.homeManager = {pkgs, ...}: {
    nixpkgs.overlays = [
      (_: prev:
        prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
          # Clang rejects pixman_image_t ** at Cairo's void ** atomic helper.
          # Drop when WezTerm updates its bundled Cairo.
          wezterm =
            if prev.wezterm.version == "0-unstable-2026-12-21"
            then
              prev.wezterm.overrideAttrs (old: {
                postPatch =
                  (old.postPatch or "")
                  + ''
                    substituteInPlace deps/cairo/cairo/src/cairo-atomic-private.h \
                      --replace-fail '_cairo_atomic_ptr_cmpxchg_return_old_impl (x, oldv, newv)' \
                                     '_cairo_atomic_ptr_cmpxchg_return_old_impl ((void **) (x), oldv, newv)'
                  '';
              })
            else prev.wezterm;
          pythonPackagesExtensions =
            prev.pythonPackagesExtensions
            ++ [
              (pyFinal: pyPrev: {
                anthropic =
                  if pyPrev.anthropic.version == "2.10.0"
                  then
                    pyPrev.anthropic.overridePythonAttrs (old: {
                      patches = (old.patches or []) ++ [./_pkgs/anthropic-darwin-refusal.patch];
                    })
                  else pyPrev.anthropic;
                # MCP 1.30 serializes an unset issuer as null. Keep full equality.
                fastmcp =
                  if pyPrev.fastmcp.version == "3.4.7" && pyFinal.mcp.version == "1.30.0"
                  then
                    pyPrev.fastmcp.overridePythonAttrs (old: {
                      postPatch =
                        (old.postPatch or "")
                        + ''
                          substituteInPlace tests/server/auth/test_oauth_proxy_storage.py \
                            --replace-fail '"cimd_fetched_at": None,' '"cimd_fetched_at": None, "issuer": None,'
                        '';
                    })
                  else pyPrev.fastmcp;
              })
            ];
        })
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
        # version and both hashes come from flake.lock. A local build that added
        # the missing memoria-core outputHash for 0.200.0 lived here until the
        # bump to 0.201.1 (#254), which pins memoria-core from crates.io.
        decapod = inputs.decapod.packages.${final.stdenv.hostPlatform.system}.default;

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
