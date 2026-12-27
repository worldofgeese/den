---
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-brainstorm
title: "Marble Dominion & Self-Expression Expansion (Phase 10–15)"
date: 2026-12-04
status: brainstormed
author: copilot
---

# Goal Capsule

Expand **Marble** from a single-host + 2-peer maintenance factory into an **autonomous, voice-conversational Tailnet Praetorian, Edge-to-Basement Operator, Predictive Failure Whisperer, and Self-Expressive Homelab Persona** spanning Linux, Windows (`desktop-6071t21`), NAS (`mother`), Forgejo (`paphos`), Android (`pixel-fold`), Cloudflare, and Porkbun — driven natively by Gas City v2 formulas, free-tier compute arbitrage, and zero-button two-way Telegram voice/text chat.

# Product Contract

## 1. Users, Medium & Voice
- **Primary user:** Tao (via Telegram chat, text and voice notes — **no inline button decks**).
- **Two-way conversational channel:** Tao talks directly back to Marble in Telegram. Incoming voice notes are transcribed via **Groq Whisper** (`whisper-large-v3-turbo`, free tier via existing Groq key); Marble replies in warm, plain conversational English (Humanizer + Simple English), mirroring voice notes with **Groq TTS** (or local Piper/Kokoro fallback) and dropping short voice notes on major milestones/rescues.
- **Sunday Living Tapestry:** Weekly generative SVG/PNG "Homelab Weather Map & Zine" summarizing uptime streaks, CPU/disk trends, commits shipped, self-upgrades, and backups, sent as a Telegram photo with a brief fireside chat.

## 2. Capabilities & Pillars (Phases 10–15)

### Phase 10 — Two-Way Conversational Telegram + Groq Voice Bridge
- Long-polling or webhook listener in Marble (`telegram-inbox` order/service) accepting Tao's direct text & voice replies.
- Groq Whisper STT for `.ogg`/`.oga` Telegram voice notes → routed as direct requests/answers into Gas City (`gc mail` / `marble-request` formula).
- Groq TTS voice reply synthesis (mirroring voice messages + optional big-event highlights).
- Retire any button-heavy UX in favor of natural back-and-forth chat.

### Phase 11 — Tailnet Praetorian: Cross-OS `topgrade --yes` + Live Profiling + Upstream Hunter
- Install **`tailscale/tailscale-skill`** inside Marble's agent skills directory (already installed on workstation).
- Dynamic peer discovery via `tailscale status --json` covering personal online nodes:
  - **Linux:** `loving-kypris`, `mahakala`, `mother`, `paphos`, `oracle`, `docktail-host`, `tincan-relay`
  - **Windows:** `desktop-6071t21` (OpenSSH / WinRM / PowerShell + `topgrade --yes` + Windows Event Log / perf counters)
  - **Android:** `pixel-fold` (Nix-on-Droid SSH port 8022)
  - **Excluded by default:** `m-02877` (work Mac; deployment/automation isolation boundary).
- Pre-upgrade snapshot guard where supported (Btrfs/ZFS/rpm-ostree/Nix generation/Windows restore point) before running `topgrade --yes`, with autonomous stderr diagnosis, remediation, and retry.
- Weekly 30-second performance & papercut patrol (`perf`/`systemd-cgtop`/`powertop` on Linux; `Get-Counter`/`Get-Process` on Windows) diffed against per-host rolling baselines.
- Autonomous upstream issue filing (GitHub/Forgejo) with minimal repro + version receipts; candidate PRs staged and announced in Telegram chat before external push.

### Phase 12 — Cloudflare & Porkbun Domain/Edge Superpowers + Immortal Edge Twin
- Execute official **Cloudflare Agent Setup** (`https://developers.cloudflare.com/agent-setup/prompt.md`) for Marble (Cloudflare skills + MCP + `cf` CLI) and verify token/OAuth custody.
- Onboard **Porkbun AI Agent** (`https://porkbun.com/ai-agents`: `@porkbunllc/cli` + `@porkbunllc/mcp-server` / JSON API v3) with built-in guardrails:
  - Read-only inventory, DNS sync/audit, SSL/WHOIS checks, and Cloudflare zone handoff run autonomously.
  - **Billable or destructive Porkbun operations** (registrations, renewals, transfers, deletes) run `dryRun=true` first and require Tao's explicit chat confirmation before execution.
- Upgrade `kypris-deadman` Worker into **`marble-edge` (Immortal Twin)**: on >30m heartbeat loss from `loving-kypris`, probe `mother`, `paphos`, and WAN/router health to classify ISP outage vs power loss vs host panic before alerting Tao.

### Phase 13 — Free-Tier Compute Arbitrage Engine (`ketch` + `sharp-search` + `agent-browser`)
- Equip Marble with **`ketch`**, **`Belluxx/sharp-search`** (Reddit/web search passing bot checks without API keys), and Vercel's **`agent-browser`**.
- Weekly discovery patrol: scan Reddit (`r/LocalLLaMA`, `r/OpenCode`, `r/selfhosted`, etc.) and web for newly launched free-tier LLM API providers.
- Autonomous sandboxed evaluation + zero-spend account registration (using dedicated Marble email alias, stored directly in `gopass`/Podman secrets) → auto-benchmarked for context window, max_tokens, latency, and coding pass-rate → dynamically registered into OmniRoute's `marble-free` combo with automatic retirement of degraded tiers.

### Phase 14 — Predictive Failure Whisperer & Living Architecture Atlas
- Cross-Tailnet predictive health telemetry: `smartctl` SMART attributes & NVMe wear, Btrfs/ZFS scrub errors, disk growth linear regression ("`/volume1` hits 85% in N weeks"), UPS battery health, TLS cert expirations, and Cloudflare/Porkbun domain renewal horizons.
- Zero-drift Living Architecture Atlas on `paphos`: auto-regenerated Mermaid Tailnet topology, port/service matrix, and bare-metal 15-minute rebuild runbooks whenever quadlets, Compose files, Tailscale ACLs, or Nix modules change.

### Phase 15 — Darwinian Homelab (Safe Chaos Drills + A/B Evolution + Sunday Zine)
- Scheduled micro-chaos drills inside ephemeral rehearsals (dependency kill, DNS stall, 502 injection) verifying alerts, deadman, and auto-recovery meet SLA; any blind spot auto-files a `marble-self` bead.
- Safe A/B performance benchmarking & tuning loop (Forgejo latency, Postgres p99, container startup) with automatic rollback on regression.
- Sunday Night **Living Tapestry** generative SVG/PNG fleet zine + conversational fireside summary in Telegram.

## 3. Explicit Assumptions & Guardrails (Autopilot Decisions)
- **`m-02877` excluded** from Tailnet patrol by default to respect host/deployment isolation boundaries (opt-in toggle in fleet manifest).
- **Porkbun spend safety:** `dryRun=true` + chat confirmation for any billable/destructive registrar operation; DNS/read/audit autonomous.
- **Upstream etiquette:** Auto-file verified issues with full receipts; confirm in chat before opening external PRs.
- **Voice medium:** Mirror Tao's medium (voice reply to voice note) + short voice notes on major milestones.
- **Native Gas City first:** Every phase is expressed as native Gas City v2 formulas (`formulas/*.toml`) + orders (`orders/*.toml`) + unit tests in `marble/city/tests/`.

## 4. Success Criteria
1. All 6 phases decomposed into tracked `bd` epics and leaf beads with explicit dependencies.
2. Core phased Gas City formula (`marble-dominion-patrol.toml`) authored, validated by `gc doctor` (0 failures), and live-applied into `marble`.
3. `tailscale-skill` installed both locally and inside Marble's agent skill surface.
4. All 13 confirmed stale `kypris` Forgejo tokens revoked and `home-manager-832c.12.10.1.1.1` closed.
