# atui

One terminal UI for Grok Bots and Claude Code, written in Odin.

The UI is an [Agent Client Protocol](https://github.com/agentclientprotocol/agent-client-protocol) (ACP) client. Each backend runs behind an ACP agent, so Grok Bots and Claude Code look and behave the same in the UI.

> **Status: phase 0 done, phase 1 (credentials) next.** Both binaries build but do nothing yet. Odin's own TLS client reaches the Grok Bot server, so HTTPS needs no C library (gate D1). See [`docs/roadmap.md`](docs/roadmap.md) for the plan.
>
> This is a personal tool. It is not built for distribution. The Grok Bot agent uses a private, undocumented API, which can change or break at any time.

## Parts

| Part | Binary | What it does | Status |
|---|---|---|---|
| Grok Bot agent | `grokbot-acp` | ACP agent that talks to the Grok Bot cloud. Reuses the desktop app's login. | Planned (phases 1–7) |
| Terminal client | `agent-tui` | The TUI. Starts each agent as a child process and talks JSON-RPC over stdio. | Planned (phases 8–9) |
| Claude Code adapter | to decide | ACP agent for Claude Code. | Decision deferred (spec section 7) |

Architecture, protocols, and design decisions are in [`docs/spec.md`](docs/spec.md).

## Requirements

- Linux
- [Nix](https://nixos.org) with flakes enabled

Odin must be `dev-2026-12` or later, because `core:crypto/tls` verifies server certificates only since 2026-11-28. nixpkgs still ships `dev-2026-11a`, so `flake.nix` pins `dev-2026-12` itself. You do not need to install Odin separately.

The project uses no C library at runtime. Odin's TLS client supports TLS 1.3 only, which the Grok Bot server accepts.

## Development

```sh
nix develop          # shell with odin (pinned), ols, and just
just                 # list the recipes
just build           # bin/grokbot-acp and bin/agent-tui
just check           # type-check every package
just test            # odin test tests
just tls-check       # gate D1 again; run it after each Odin bump
```

Packages import each other through the `atui` collection, for example `import "atui:shared/http"`. The justfile passes `-collection:atui=src`, and `ols.json` declares the same collection for the editor.

The dev shell sets `ODIN_ROOT` to the pinned compiler, so `ols` resolves `core:` and `vendor:` against the same version as the build.

Format the Nix files with `nix fmt`.

## Layout

```
docs/
  spec.md       what to build and why
  roadmap.md    phases, exit tests, decision gates
src/
  shared/acp/   JSON-RPC framing and ACP message types
  shared/http/  minimal HTTP/1.1 client over core:net and core:crypto/tls
  agent/        grokbot-acp
  client/       agent-tui
tests/          odin test
flake.nix       pinned Odin and the dev shell
justfile        task runner
ols.json        editor collection for atui:
```
