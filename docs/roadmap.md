# Roadmap: one terminal UI for Grok Bots and Claude Code

Status: draft, 2026-12-04. Companion to `spec.md`. Section numbers like "spec 4.6" point to that file.

## 1. Overview

The project goes from a command-line Grok Bot client to a full terminal UI with Grok Bots and Claude Code side by side. Each phase removes one risk or adds one capability. Each phase ends with an exit test that I can run.

The plan has four milestones:

| Milestone | What I can do | After phase |
|---|---|---|
| M1 | Chat with a Grok Bot from the command line | 4 |
| M2 | Use my Grok Bots from any ACP client, approvals and forms included | 6 |
| M3 | Use `agent-tui` as my daily Grok Bot client | 9 |
| M4 | Use Claude Code and Grok Bots in the same UI | 10 |

The phases, in order:

| Phase | Name | Size | Main risk removed |
|---|---|---|---|
| 0 | Setup and TLS check | S | Odin's TLS cannot reach `api2.cursor.sh` |
| 1 | Credentials | S | I cannot read the app's login |
| 2 | HTTPS and first API call | M | The API rejects my requests |
| 3 | Token lifecycle | S | A refresh signs out the desktop app |
| 4 | Command-line chat (M1) | M | The turn rules do not work |
| 5 | ACP agent core | M | My ACP messages are wrong |
| 6 | Interactive entries (M2) | M | Approvals and forms do not round-trip |
| 7 | Updates outside turns | S | I miss bot messages |
| 8 | TUI foundation | L | The terminal layer is unreliable |
| 9 | TUI as ACP client (M3) | L | The UI is not good enough for daily use |
| 10 | Claude Code (M4) | M to L | The Claude Code option does not fit |
| 11 | Packaging and polish | S to M | None |

Sizes are rough guesses for evenings and weekends: S is one or two evenings, M is about one weekend, L is two weekends or more. I will adjust them after phase 2.

## 2. Decision gates

Some phases end with a decision. The roadmap after the gate depends on the answer.

| Gate | After phase | Question | If yes | If no |
|---|---|---|---|---|
| D1 | 0 | Does `core:crypto/tls` connect to `api2.cursor.sh` and verify its certificate? | Pure Odin HTTPS | Use `vendor:curl` behind `http_post` |
| D2 | 3 | Does a token refresh sign out the desktop app? | Use only the app's tokens. Refresh only when the app has not run for a long time. | Refresh freely |
| D3 | 6 | Is the private API stable enough, and am I comfortable with the terms risk? | Continue to the TUI | Stop, or wait for an official API |
| D4 | 8 (start) | Keys: Helix-style modal, or plain? Renderer: my own cell grid, or microui? | Record in spec 5.6 and Q7 | |
| D5 | 10 | Which Claude Code option (spec 7)? | Record in spec 7 | |

## 3. Phases

### Phase 0. Setup and TLS check (S)

**Goal.** Build Odin code on NixOS, and prove that Odin's TLS client reaches the Grok Bot server.

**Tasks:**

- Get Odin `dev-2026-12` or later. nixpkgs has `dev-2026-11a`. Use an `overrideAttrs` on the nixpkgs package, or a dev shell with the release binary.
- Create the repository with one shared package and two binaries:

  ```
  src/
    shared/acp/      JSON-RPC framing and ACP message types (agent and client)
    shared/http/     http_post
    agent/           grokbot-acp
    client/          agent-tui
  tests/
  ```

- Build the `tlsget.odin` example from `core/crypto/tls/example`. Run it against `https://api2.cursor.sh/`.
- Set up `odin test` for the `tests/` folder.

**Exit test.** `tlsget` prints an HTTP status line from `api2.cursor.sh`, with certificate verification on. Gate D1 is answered.

**Result, 2026-12-04.** Done. D1: yes, pure Odin HTTPS. `just tls-check` prints `HTTP/1.1 200 OK`. A wrong root and a wrong host name are both rejected. See spec 4.3.

### Phase 1. Credentials (S)

**Goal.** Read and decrypt the desktop app's login (spec 4.2).

**Tasks:**

- AES-128-CBC decryption on top of `core:crypto/aes` ECB, with PKCS#7 padding removal.
- PBKDF2-HMAC-SHA1 with `core:crypto/pbkdf2`.
- Unit tests with published vectors: RFC 6070 test 1 for PBKDF2-HMAC-SHA1, and NIST SP 800-38A section F.2.2 for CBC-AES128 decryption.
- Parse `sand-secrets.json` and the nested `cursor-accounts` JSON string.
- Decode the JWT payload and read `exp`.
- Write the token cache with mode `0600` in a `0700` directory.
- The `grokbot-acp login` command (spec 4.12).
- Answer Q1: is `cursor-machine-id` plaintext?

**Exit test.** `grokbot-acp login` prints the account key and the token expiry. The unit tests pass. A search of the command output and the log finds no token.

### Phase 2. HTTPS and first API call (M)

**Goal.** Make one authenticated call to the Grok Bot API (spec 4.3 and 4.4).

**Tasks:**

- `http_post` over TCP and TLS: HTTP/1.1, `Content-Length`, chunked responses, 30 s timeout, 4 MiB limit.
- The header set, with the version from `desktop-status.json`.
- The checksum, with a unit test that uses the spec test vector (`paaotuPH`).
- `ListGrokBotAgents` and the `grokbot-acp bots` command.
- Put all API calls in one file, so that an API change touches one place.

**Exit test.** `grokbot-acp bots` lists my bots with their ids. The checksum test passes.

### Phase 3. Token lifecycle (S)

**Goal.** The agent keeps working for days without manual action (spec 4.2).

**Tasks:**

- The token selection rule (cache, then app, then refresh).
- The refresh call to `/oauth/token`.
- The 401 rule: discard the access token and retry once.
- Answer Q2. Force a refresh, then restart the desktop app and check that it is still signed in. Record the answer in spec section 10.

**Exit test.** The agent works across a token expiry. Gate D2 is answered.

### Phase 4. Command-line chat (M), milestone M1

**Goal.** A full conversation turn from the command line (spec 4.5 and 4.6).

**Tasks:**

- Read transcript entries. Decode the base64 bodies. Parse `seq` as `i64`.
- The rendering rules for each message type.
- `grokbot-acp tail <bot> [n]`.
- `grokbot-acp send <bot> <text>`, with the full turn model: baseline, send, send status, polling, completion, timeout.
- Ctrl-C cancels the turn and exits cleanly.
- Save real entry bodies as test fixtures, with personal data removed. Use them for rendering tests.

**Exit test.** I send a question with `send`. The reply prints, and the turn ends after the quiet grace. A rejected send prints the reason. The rendering tests pass on the fixtures.

### Phase 5. ACP agent core (M)

**Goal.** `grokbot-acp` runs as an ACP agent (spec 4.9 and 4.10).

**Tasks:**

- `shared/acp`: read one JSON object per line from stdin, write one per line to stdout, match responses to requests by id.
- The main loop with `poll()` and per-turn state machines.
- `initialize`, `authenticate`, `session/new`, `session/prompt`, `session/cancel`, `session/resume`, `session/set_config_option`, `session/set_model`, `session/load`.
- The session bindings file.
- Logs to stderr and to the log file. Nothing but protocol messages on stdout.
- Golden tests: a script of client messages goes in, and the agent output is compared to an expected file. The tests use a fake backend, so they make no network calls.

**Exit test.** The golden tests pass. A real turn works in one existing ACP client, for example Toad. Toad is a test tool only. It is not a project dependency.

### Phase 6. Interactive entries (M), milestone M2

**Goal.** Approvals, forms and widgets work from the client (spec 4.7).

**Tasks:**

- Requests from the agent to the client, and resumption of the turn when the response arrives.
- `local-tool-permission` and `auto-review-approval` through `session/request_permission`.
- `user-form` through `elicitation/create`, with the schema rule. Dismiss on cancel.
- `widget` through `session/request_permission`.
- The text fallback when the client has no elicitation capability.
- Detection of the settled state of each interaction.
- Trigger each interaction type on purpose with a real bot. Save each entry body as a fixture.

**Exit test.** Each of the four interaction types completes once, end to end, on a real bot. Gate D3 is answered.

### Phase 7. Updates outside turns (S)

**Goal.** I see bot messages that arrive when no turn is open (spec 4.8).

**Tasks:**

- Poll each bound session every 30 s when no turn is open.
- Store the last `seq` sent to the client for each session, so that a restart does not send duplicates.
- Back off on HTTP 429. Record what I learn for Q3.
- Investigate bot threads (Q5). Decide whether a thread becomes its own ACP session.

**Exit test.** A routine result appears in the client without a prompt from me. A restart of the agent shows no duplicate messages.

### Phase 8. TUI foundation (L)

**Goal.** A reliable terminal layer and an empty UI frame (spec 5.3 and 5.5).

**Tasks:**

- Decide gate D4. Spike the renderer question (Q7) for one evening before I commit.
- Terminal setup: raw mode, alternate screen, restore on exit, on `SIGINT`, `SIGTERM` and on crash.
- Input decoding: keys, escape sequences, bracketed paste, UTF-8.
- A cell grid with double buffering. Only changed cells are written.
- Unicode display width for CJK text and emoji.
- The layout: session pane, transcript pane, dialog, input line, status line.
- A multi-line input editor with history.
- The Earl Grey theme.

**Exit test.** The UI scrolls a fake transcript of 10,000 lines without lag. Resize works. After `kill -TERM` and after a forced crash, the terminal is in its normal state.

### Phase 9. TUI as ACP client (L), milestone M3

**Goal.** `agent-tui` replaces the desktop app for Grok Bot chat (spec 5).

**Tasks:**

- `agents.ini`, and the start of agent processes with pipes for stdin and stdout.
- A JSON-RPC client on `shared/acp`.
- The session list, with unread counts.
- Transcript rendering: the Markdown subset, tool call blocks, plans.
- The sanitising rule for all agent text, with tests that use hostile input (escape sequences, OSC, C1 characters).
- The permission dialog and the form dialog.
- Cancel of the open turn.
- Agent crash handling: show the error, offer a restart, keep the transcript on screen.
- The status line.

**Exit test.** For one week, I use only `agent-tui` for Grok Bot chat. I write down each time I need the desktop app, and why.

### Phase 10. Claude Code (M to L), milestone M4

**Goal.** Claude Code sessions in the same UI (spec 7).

**Tasks:**

- Spike option A: run `claude-agent-acp` with Node from a `nix shell`, connected to `agent-tui`. Check that my subscription login works. Note which Claude Code features I miss.
- Spike option B: record the real stream-json lines of my Claude Code version for one session with a tool call and a permission request.
- Look at options C and D for one evening each.
- Decide gate D5 with the criteria in spec 7. Record the decision and the reasons.
- Build the chosen option.
- List past Claude Code sessions from `~/.claude/projects`. Read only the id, the date and the first prompt. Tolerate any format change.
- Render diffs in tool call blocks.

**Exit test.** A Claude Code session and a Grok Bot session run side by side in `agent-tui`, with the same keys. I can resume a Claude Code session that I started in the normal `claude` UI.

### Phase 11. Packaging and polish (S to M)

**Goal.** Both binaries install and update with the rest of my system.

**Tasks:**

- A Nix derivation for each binary, with the Odin override.
- A Home Manager module in `/etc/nixos/home/agent-tui.nix`, which also writes `agents.ini`. New files need `git add` before the rebuild.
- Desktop notifications with OSC 777, if foot supports them.
- Search in a transcript.
- A short README with the configuration and the keys.

**Exit test.** `nixos-rebuild switch` installs both binaries and the configuration.

## 4. Definition of done for version 1

Version 1 is done when all goals of spec section 2 are met:

- G1. I chat with any of my bots from `agent-tui`.
- G2. I answer approvals and forms from `agent-tui`.
- G3. Bot messages that arrive outside my turns appear in `agent-tui`.
- G4. Claude Code sessions run in `agent-tui`, with the same layout and keys.
- G5. Except for the Claude Code option chosen at gate D5, the project uses no C library and no other runtime.

## 5. Maintenance

The Grok Bot API is private. It can change at any time.

- Once a week, read the changelogs of `ScriptedAlchemy/grok-bot-cli` and `CallMeHFK/grokbot-t3-bridge`. Their fixes show what changed in the API.
- Keep the fixtures from phases 4 and 6 up to date. A new fixture that breaks a test shows a format change.
- Once a month, check docs.grok.com for an official API. An official API would replace most of the agent.

## 6. Later, not planned

These items are outside version 1. I can add them when version 1 is done.

| Item | Note |
|---|---|
| Other ACP agents (Codex, Gemini CLI) | One line in `agents.ini` each, if they speak ACP |
| HTTP connection reuse | Fewer TLS handshakes during polling |
| `v11` token storage | Needs a Secret Service client over D-Bus |
| Images in prompts | Needs the image prompt capability in the agent |
| Bot administration | The desktop app does this today |
| An Odin-native Claude Code adapter | Only if option A is chosen first and Node becomes a problem |
