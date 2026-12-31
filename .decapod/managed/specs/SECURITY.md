# Security

## Threat Model
```mermaid
flowchart LR
   U[User/Client] --> A[Application Boundary]
   A --> D[(Data Stores)]
   A --> X[External Dependencies]
   I[Identity Provider] --> A
   A --> L[Audit Logs]
```

## STRIDE Table
| Threat | Surface | Mitigation | Verification |
|---|---|---|---|
| Spoofing | Auth boundary | strong auth + token validation | auth tests |
| Tampering | State mutation APIs | integrity checks + RBAC | integration tests |
| Repudiation | Critical actions | immutable audit logs | log review |
| Information disclosure | Data at rest/in transit | encryption + classification | security scans |
| Denial of service | Hot paths | rate limit + backpressure | load tests |
| Elevation of privilege | Admin interfaces | least privilege + policy checks | authz tests |

## Authentication
- Identity source: human SSH access to servers (`kypris@paphos`,
  `nixos@oracle`) is public-key only. The authorized keys are each host's
  explicit keys plus `modules/_worldofgeese.keys`, a vendored copy of
  `https://github.com/worldofgeese.keys` that is reviewed in git. Servers never
  read GitHub when they evaluate keys, so a GitHub-side change cannot add
  access or break upgrades without a merged commit.
- Token/session lifetime:
- Rotation and revocation: change the key on GitHub, refresh the vendored file
  (the command is in `modules/_github-ssh-keys.nix`), merge, and upgrade the
  hosts. A key that is removed only on GitHub stays authorized until that
  refresh is merged and deployed. To revoke a compromised key, refresh and run
  `sudo systemctl start nixos-upgrade.service` on each host. Do not wait for
  the timer.

## Authorization
- Role model:
- Resource-level policy:
- On mahakala, the deployed `polkit-networkmanager-netdev` rule in
  `guix/system.scm` grants `org.freedesktop.NetworkManager.*` to users in
  `netdev` without an authentication agent. The rule deliberately omits local
  and active session predicates because `desktop-cgroups` moves clients out of
  the elogind session cgroup. Thus, `netdev` membership also grants
  NetworkManager administration in SSH and batch sessions.
- Privilege escalation controls: on M-02877 the user is an admin only while SAP
  Privileges grants it. `security.sudo.extraConfig` in `modules/M-02877/darwin.nix`
  grants `darwin-rebuild switch *` and the exact `sudo -E` commands of Homebrew's
  `pkg` cask upgrades without a password. These rules let any process that runs
  as the user act as root: `darwin-rebuild` can switch to any flake, and the
  Homebrew rules can delete any file or install any package. The `pkg` rules add
  no capability that the `darwin-rebuild` rule does not already give. Make sure a
  changed rule passes `visudo -c -f` on the built
  `etc/sudoers.d/10-nix-darwin-extra-config` before a deploy. A sudoers parse
  error stops `sudo`, and without admin only an `osascript` admin dialog can
  repair it.

## Data Classification

Personal data (the home lab, personal repositories, private life) does not
belong in the team Signet: team recall is not partitioned per engineer, and a
team delete is a soft delete that keeps versions for the admins. On M-02877 the
`_signet_store` zsh hook (`modules/M-02877/agent-integrations.nix`) sends
sessions in personal repositories to the personal Signet on `127.0.0.1:3850`;
everything else stays on the team store. The allow-list is explicit, because
owning a fork does not make its content personal.
| Data Class | Examples | Storage Rules | Access Rules |
|---|---|---|---|
| Public | docs, non-sensitive metadata | standard | unrestricted |
| Internal | operational telemetry | controlled | team access |
| Sensitive | tokens, PII, secrets | encrypted | least privilege |

## Sensitive Data Handling
- Encryption at rest:
- Encryption in transit:
- Redaction in logs:
- Retention + deletion policy:

## Supply Chain Security
- Review every URL and key change in `nix-caches.conf` as a fleet-wide trust change. Any listed signer can supply any store path. Verify the public key against the publisher, not a failing build log. Never disable signature checks or automatically accept flake settings. The cache list contains no credentials and grants no upload access.
- Recommended scanners: `npm audit`, `osv-scanner`, `snyk`
- Dependency update cadence:
- Signed artifact/provenance strategy: each deploy target that holds a signing
  key signs every commit and every tag (ARCHITECTURE.md, Commit and Tag
  Signing). M-02877 signs with SSH and mahakala with OpenPGP. GitHub shows a
  commit as Verified when its key is a signing key of the account of the
  committer. paphos, oracle and pixel-fold hold no signing key and do not sign.
- The Agent Tincan client, `~/.local/bin/tincan` on M-02877 and mahakala, is
  replaced outside Nix and Guix every 6 hours by `modules/tincan-upgrade.sh`.
  `tincan upgrade` installs the relay's build only after its sha256 matches the
  relay's manifest, so trust rests on the tailnet-only relay
  (`tincan-relay.hound-celsius.ts.net`), not on a signature. A missing binary
  is bootstrapped from the agenttincan.com installer pinned to the latest
  `mvanhorn/agent-tincan` GitHub release tag.
- The personal Signet on M-02877 (`modules/M-02877/signet.nix`) is a binary
  built outside upstream: release `v1.0.2-next.2670-den.1` on the
  worldofgeese/signetai fork, built by hand on M-02877 from fork commit
  c4d3830d7 (upstream tag v1.0.2-next.2670 plus Signet-AI/signetai#2605) with
  `bun run build:native-bun`. It is ad-hoc signed, not Developer ID signed,
  and there is no CI run behind it; trust rests on the pinned sha256 in the
  Nix fetch and on that commit. Unlike the earlier podman container in a VM,
  it runs unconfined as the user, with full access to the user's files, and
  its daemon binds 127.0.0.1:3850 with no key. Replace it with an upstream
  release once #2605 ships.

## Secrets Management
| Secret | Source | Rotation | Consumer |
|---|---|---|---|
| `LEGO_GATEWAY_API_KEY` | `secretspec` provider, named (not stored) in `gateway.json` | provider-managed | every CLI coding agent, Emacs agent-shell, headroom |
| Every `secretspec.toml` secret (M-02877) | `secretspec.age`, age ciphertext committed to the repo, post-quantum (ML-KEM-768 + X25519) recipient | re-encrypted on every `secretspec set` | shell init, agents, `just cachix-push`, `hm-app-signing` |
| secretspec.age decryption key (M-02877) | Secure Enclave, post-quantum (mlkem768p256tag), access control `none`; handle in `~/.config/secretspec/se-identity.txt`, created by `just secretspec-se-setup` | new Mac: new key, then re-encrypt with the backup key | any process running as the user, on this Mac only |
| secretspec.age backup key | password manager only (`AGE-PLUGIN-PQ-1...`, mlkem768x25519) | manual: new key, then re-encrypt | `just secretspec-se-setup` on a new Mac |
| pr-reviewer GitHub token (M-02877) | `~/Library/Application Support/pr-reviewer/config.toml`, AES-GCM encrypted under a sibling 0600 keyfile plus a key derived from IOPlatformUUID and `$USER`; never in Nix | manual: `pr-reviewer config set-token` | `com.dktaohan.pr-reviewer` launchd agent; passed to git per-process via `GIT_CONFIG_*` env, never written to a clone's `.git/config` |
| pr-reviewer gateway virtual key (M-02877) | `~/Library/Application Support/pr-reviewer/gateway.key`, plaintext, 0600, FileVault at rest; a dedicated key so a locked keybag cannot block background reviews; never in Nix (the store holds only its path) | manual: replace the file | `com.dktaohan.pr-reviewer`'s claude harness, read per call by `apiKeyHelper` |
| Gateway key last-known-good cache (M-02877, any host using `gateway.keyCommand`) | `~/.local/state/gateway-key.cache`, plaintext, 0600, FileVault at rest; copy of `LEGO_GATEWAY_API_KEY` written by `gateway.keyCommand` after each successful secretspec lookup, so a locked keybag does not fail agents in flight; never in Nix | automatic: refreshed on the next unlocked lookup after the secret changes; delete the file to force a fresh lookup | `gateway.keyCommand` (pi, Caveman Code, omp, Claude Code shell token, Doom agent-shell), read only when secretspec misses |
| Team Signet API key (M-02877) | `~/.config/signet/token`, 0600, from LEGO/devrel-infra `projects/aws-signet` `scripts/enroll.sh`. `signet connect pi` also writes it into the header of `~/.pi/agent/extensions/signet-pi.js`, which activation (`signetPiExtensionMode`) sets to 0600 at each switch. Never in Nix | manual: enroll again, then run `signet connect pi` again | every Signet client through `SIGNET_API_KEY`; the pi extension uses its copy when `SIGNET_API_KEY` is unset |
| `DEN_SHEPHERD_TOKEN` (the fine-grained token `den-shepherd` of `worldofgeese`) | Secret of the GitHub Actions environment `shepherd` of `worldofgeese/den`. Only jobs on `main` can read it. Never in the repository or the Nix store | manual: make a new token for `worldofgeese/den` only, then run `gh secret set DEN_SHEPHERD_TOKEN --env shepherd -R worldofgeese/den` | The shepherd workflow `.github/workflows/shepherd.yml` (Dagger plan P3 to P8), which posts review requests and the label `needs-human`, and the bump workflow `.github/workflows/bump.yml` (P6), which pushes the branch `bump/flake-inputs` and opens its pull request |
| Git signing key (M-02877) | `~/.ssh/my_ssh_key`, 0600, no passphrase, FileVault at rest; never in Nix. The repository holds only the public key, in `modules/M-02877/dktaohan.nix` (`signing.allowedSigners`) and `modules/_worldofgeese.keys` | manual: make a new key, add it on GitHub as an SSH signing key and as an authentication key, then change `githubKey` and `signing.allowedSigners` | git (`ssh-keygen -Y sign` for each commit and tag), and ssh to `github.com` |
| External service auth material | managed runtime configuration | periodic | runtime services |
| Artifact signing material | managed signing service/local secure store | periodic | release pipeline |

### Credential Handling Invariant
No plaintext secret value may enter a tracked file or the Nix store. Only the
*name* of a secret and a *command* that prints it may be declared; the value
exists solely in the environment of a process about to spend it.

Ciphertext is the one exception, and only when its decryption key never enters
the repo or the store: agenix files under `secrets/`, and `secretspec.age`.
The repo is public, so a committed ciphertext must be treated as already
harvested. For that reason `secretspec.age` uses a post-quantum recipient.
It is decrypted by a Secure Enclave key that cannot be exported, and has no
access control, so it never prompts. The accepted cost is that any process
running as the user on M-02877 can decrypt it. Off that machine only the backup
key, held in a password manager, can.

This forces a documented departure from vendor setup instructions. The gateway's
own docs configure Claude Code with `ANTHROPIC_AUTH_TOKEN=<credential>`, which
suits a human exporting into their own shell but would place the value in a
world-readable store path under `home.sessionVariables` or a shell profile. The
wrapper in `modules/agent-providers.nix` therefore runs the lookup at process
start instead. Shell init is not sufficient on mahakala: Home Manager does not
own the shell there (Guix Home does, and its `bashrc` returns early for
non-interactive shells), so an export would miss agents spawned by Emacs or a
timer.

Proof obligation: after any change to credential plumbing, grep the live secret
value against the built closure and confirm zero matches. Done for `b9d6b00`.
A prior violation of this invariant -- a `vk_...` key pasted into an untracked
`~/.cave/agent/models.json` -- is recorded as `home-manager-l23`; note that it
persisted precisely because the file was unmanaged, so no deploy could correct it.

On 2026-10-30 the team Signet key was readable by every local account. The
older `signet connect pi` wrote it into `signet-pi.js` with mode 0644, under
`~/.pi/agent/extensions/` at 0755, while `~/.config/signet/token` held it at
0600. These files stay outside git and the Nix store. Signet 1.0.1 fixes
credential-bearing connector files to owner-only permissions; run `signet sync`
after upgrading to repair existing files. Activation retains its 0600 check
as a separate safeguard, without changing token roles or agent scopes.

## Security Testing
| Test Type | Cadence | Tooling |
|---|---|---|
| SAST | each PR | language linters/scanners |
| Dependency scan | each PR + weekly | supply-chain tools |
| DAST/pentest | scheduled | external/internal |

## Trust-Boundary Inventory
| Boundary | Principal/Input | Authority Granted | Validation | Audit Evidence | Failure Default |
|---|---|---|---|---|---|
| User/agent -> entrypoint | | | | | deny/reject |
| Entrypoint -> core | | | | | deny/reject |
| Core -> persistence | | | | | fail closed/transaction rollback |
| Runtime -> external dependency | | | | | timeout/degrade |
| paphos initrd -> Tang on mother (disk unlock) | paphos' clevis JWE (`/etc/secrets/initrd/root.jwe`, in the initrd), sealed to the Tang signing key on `192.168.99.200:7500` | Tang answers a key-exchange request. It never receives the LUKS passphrase. Unlocking needs both the JWE (on paphos) and a reachable Tang (on the home LAN). | The JWE pins the Tang signing-key thumbprint (`thp`). The enrollment script tests the round trip before it keeps the file. | paphos boot journal; Tang container on mother | Tang unreachable or a key mismatch leaves the root locked. The initrd waits for the passphrase over SSH (`root@paphos:2222`). |
| paphos, mahakala -> LVFS (firmware) | fwupd metadata and firmware from `cdn.fwupd.org`, applied unattended by `paphos-firmware-update` and mahakala's `fwupd-auto-apply` mcron job | fwupd writes device firmware and UEFI capsules that the platform installs at the next boot | fwupd verifies the signed LVFS metadata (jcat) and each payload's checksum against it; UEFI capsules must also carry the vendor signature the firmware accepts | fwupd history (`fwupdmgr get-history`), journal for the service or mcron job | a failed refresh or update installs nothing; the running firmware stays |
| Mahakala elogind resume hook -> HID sysfs | elogind's `post` event and enumerated HID devices | The hook writes only the `unbind` and `bind` attributes for matching `0018:06CB:76AF.*` devices | It checks the fixed device prefix and confirms each device is still bound to `hid-multitouch`; no device path comes from hook arguments | `guix/system.scm`, `guix/touchpad-resume.scm`, and the fake-sysfs regression in `scripts/test-touchpad-resume.scm` | `pre` is a no-op; a missing device, different driver, or failed write is reported and exits nonzero |
| Mahakala backlight sysfs -> desktop user | udev `add|change` events for `SUBSYSTEM=="backlight"` | `chgrp video` and `chmod g+w` on `/sys/class/backlight/%k/brightness`, so members of `video` (the desktop user) can set the panel brightness | The rule names only the fixed `brightness` attribute under `%k`; no user-supplied path is involved and no other attribute is granted | `guix/system.scm`, `/etc/udev/rules.d/90-backlight-video-write.rules`, live `ls -l` showing `root video 664` | a missing or failing rule leaves the file `root:root 0644` and the brightness keys only repaint the OSD |
| paphos -> oracle (upgrade-state probe) | paphos' SSH host key (`modules/_host-keys.nix`), used by the root `paphos-oracle-relay-check` | `upgrade-status@oracle` can only run the forced command `systemctl is-failed nixos-upgrade.service` (`restrict`: no pty, no forwarding) | oracle's host key is pinned in paphos' `known_hosts`; `StrictHostKeyChecking=yes`, user known_hosts ignored | paphos journal for `paphos-oracle-relay-check`, Telegram alert | any other output alerts `oracle-nixos-upgrade-status-unavailable` |
| Managed Pi routes (M-02877) -> Caveman -> Headroom | managed Claude and OpenAI requests, including their configured authentication, pass the `lego-claude` or `lego-openai` compatibility mount and Headroom | the proxies can inspect and compress the request, then use the approved gateway's `/claude` or `/openai` root; forwarded `x-headroom-cwd` supplies project attribution in Headroom's configured workspace | host-facing ports are loopback-only; the container's internal bind is separate. Caveman's private-network exception is `127.0.0.1`, authentication is preserved, and both protocol targets are explicit so a corporate credential cannot reach a public default. Telemetry stays off | `~/.local/state/caveman-proxy.log`, `/tmp/headroom.log`, the gateway's `/logs` | proxy failures are not an automatic direct fallback. Direct providers are explicit control routes; launchd and the watchdog retain their existing recovery duties. Cache and end-to-end recovery require separate proof, including the context-mode limitation recorded in OPERATIONS |
| paphos -> mother (Forgejo backup) | The agenix key `paphos-mother-backup-ssh-key`, used by the root `paphos-forgejo-backup` over the LAN (`192.168.99.200:2235`). mother's host key is pinned in `modules/_host-keys.nix` | mother's `authorized_keys` accepts the key only from paphos' addresses (`from=`, since 2026-10-31). A changed host key stops the backup |

## Agent and Automation Safety
- Prompt/configuration text is treated as untrusted input until evaluated by
  the repository's policy gate.
- Automation must not infer authorization, ownership, or a migration approval
  that is not present in the governed context.
- Sensitive artifacts, credentials, and untrusted attachments are not executed
  or imported as instructions.
- Every privileged mutation has an actor, scope, and durable evidence trail.
- The workflow `.github/workflows/dagger.yml` runs pull request code with a
  token that can only read, and it gets no secret. It pins each action by its
  commit.
- The token `den-shepherd` has no workflows access. So GitHub refuses a push
  from the automation that changes a file in `.github/workflows`.
- The bump job checks out `main` only. It runs `nix flake update` and
  Decapod on that code, and it pushes only to the branch `bump/flake-inputs`.
- The shepherd job checks out `main` only, and it never runs pull request
  code. It reads pull requests as data and writes only a request comment, the
  label `needs-human` and its comment. It counts only the request comments
  of its own login, so a comment by another person cannot fake a request.

## Security Change Review
- [ ] New inputs and outputs are classified.
- [ ] Trust boundaries and privilege changes are documented.
- [ ] Abuse cases cover spoofing, tampering, disclosure, denial of service, and
  privilege escalation as applicable.
- [ ] Secret handling, redaction, retention, and deletion were re-checked.
- [ ] Supply-chain and provenance implications are recorded.

## Compliance and Audit
- Regulatory scope:
- Audit evidence location:
- Exception process:

## Pre-Promotion Security Checklist
- [ ] Threat model updated for changed surfaces.
- [ ] Auth/authz tests pass.
- [ ] Dependency vulnerability scan reviewed.
- [ ] No unresolved critical/high security findings.

## Strongest Security Primitives
Describe the security primitives and security controls implemented in this repository.

## Security Practices
- **Least Privilege**: Ensure minimal access permissions for all subsystems and roles.
- **Input Validation**: Strictly validate all inputs at trust boundaries.
- **Secure Storage**: Encrypt sensitive data at rest and in transit.

<!-- decapod:codebase-contract:start -->

## Codebase Contract Snapshot

- Security/policy/auth surfaces (1): `.github/workflows/eval-targets.yml`
<!-- decapod:codebase-contract:end -->

<!-- decapod:codebase-attestation:start -->

## Codebase Attestation

- Repository signal fingerprint: `22cb982519cf7dadce9bef5738279583731f03b035e518174cc1cb4f34011d48`
- Significant implementation surfaces: `.beads/` (1 files), `.dagger/` (12 files), `.github/` (8 files), `README.md/` (1 files), `docs/` (2 files), `modules/` (2 files), `scripts/` (22 files), `terraform/` (2 files)
- Refreshed from the current codebase by `decapod rpc --op specs.refresh`
<!-- decapod:codebase-attestation:end -->
