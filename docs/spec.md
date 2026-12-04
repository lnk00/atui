# Spec: one terminal UI for Grok Bots and Claude Code

Status: draft, 2026-12-04. Owner: me. Audience: me, and any agent that helps me build it.

## 1. Summary

I want one terminal UI where I talk to my Grok Bots and to Claude Code. Both look and behave the same in this UI. Claude Code stays my tool for code. Grok Bots stay my tool for everything else.

The UI does not talk to each backend directly. It is a client of the Agent Client Protocol (ACP). Each backend sits behind an ACP adapter. The UI renders one event model, so the two backends look the same by construction.

The project has three parts:

| Part | What it is | Language | Status |
|---|---|---|---|
| Grok Bot agent | An ACP agent that connects to the Grok Bot cloud | Odin | Build first |
| Terminal client | The TUI, an ACP client | Odin | Build second |
| Claude Code adapter | An ACP agent for Claude Code | To decide | Decision deferred (section 7) |

Working names: `grokbot-acp` for the agent binary, `agent-tui` for the client binary. I can rename them later.

## 2. Goals and non-goals

### Goals

- G1. I can chat with any of my Grok Bots from the terminal, without the desktop app window.
- G2. I can answer the bots' approval requests and forms from the terminal.
- G3. I see messages that bots post outside my own turns (routines, group chats).
- G4. I can use Claude Code sessions in the same UI, with the same layout and keys.
- G5. The project has the fewest possible runtime dependencies. The target is zero C libraries.

### Non-goals

- Distribution to other people. This is a personal tool (section 9 explains why).
- Windows and macOS.
- Grok Bot voice calls.
- Grok Bot administration: create or delete bots, manage skills, manage groups. The desktop app stays the tool for these.
- A full login flow. The desktop app does the first login. This project reuses that login.

## 3. Architecture

```
                 agent-tui (Odin)
                 ACP client, renders one event model
                 JSON-RPC 2.0, one JSON object per line, over stdin/stdout
                /                                      \
  grokbot-acp (Odin)                           Claude Code adapter
  ACP agent                                    ACP agent (option chosen in section 7)
        |                                              |
  HTTPS, Connect-JSON                          local `claude` process
  api2.cursor.sh                               my CLAUDE.md, tools, MCP servers,
  aiserver.v1.GrokBotService                   permissions, subscription login
```

The client starts each agent as a child process. The client sends requests on the child's stdin. The agent sends responses and notifications on its stdout. The agent writes logs to stderr and to a log file, never to stdout.

One agent process serves many ACP sessions. For `grokbot-acp`, one session is bound to one bot.

## 4. Grok Bot agent (`grokbot-acp`)

### 4.1 Overview

`grokbot-acp` is a port to Odin of `grokbot-acp.mjs` from the repository `CallMeHFK/grokbot-t3-bridge` (version 0.2.1, MIT licence). The port keeps the text chat and the interactive entries. The port drops these parts of the original:

| Dropped | Lines in `grokbot-acp.mjs` | Reason |
|---|---|---|
| Voice calls and the WebSocket | 518 to 937 | Non-goal |
| Chinese UI strings, weather card | 183 to 234, and inline strings | Not needed |
| `extractUserText` (unwraps `<user_request>` tags) | 502 to 516 | T3-specific |
| `GROKBOT_WIDGET_CARD` and `GROKBOT_VOICE` flags | various | Replaced by fixed behaviour |

The Grok Bot API is private. The bridge author found it by reverse engineering the desktop app. All API facts in this section come from `grokbot-acp.mjs` and from `ScriptedAlchemy/grok-bot-cli`. xAI documents none of it. The API can change without notice.

### 4.2 Credentials

**Source.** The desktop app stores the login in `~/.config/Grok Bot/sand-secrets.json`. The file has these top-level keys: `cursor-accounts`, `cursor-machine-id`, `local-exec-file-key`, `version`.

- `cursor-accounts` is a JSON string. Decoded, it is `{active: <key>, accounts: {<key>: {...}}}`.
- The active account has `cursor-access-token` and `cursor-refresh-token`. Both are encrypted.
- `cursor-machine-id` goes into the checksum header (section 4.4). The bridge uses it as-is. I assume it is plaintext. Phase 1 must confirm this.

**Decryption.** The app uses Chromium's local secret storage format.

1. Decode the value from base64.
2. Read the first 3 bytes. They are the format prefix, `v10` or `v11`.
3. Derive the key: PBKDF2-HMAC-SHA1, password from the table below, salt `saltysalt`, 1 iteration, 16 bytes.
4. Decrypt the rest with AES-128-CBC. The IV is 16 bytes of `0x20` (space).
5. Remove the PKCS#7 padding.

| Prefix | Password | Supported |
|---|---|---|
| `v10` | `peanuts` | Yes. My machine uses this format. |
| `v11` | A Secret Service item: application `Grok Bot`, label contains `Safe Storage` | No. Return a clear error. |

The access token is a JWT. Its expiry is the `exp` claim of the payload (base64url JSON, second segment).

**Cache.** The agent caches tokens in `~/.local/state/grokbot-acp/creds.json`, mode `0600`. The directory has mode `0700`.

**Refresh.** The refresh call is:

```
POST https://api2.cursor.sh/oauth/token
content-type: application/json

{"client_id": "OzaBXLClY5CAGxNzUhQ2vlknpi07tGuE",
 "grant_type": "refresh_token",
 "refresh_token": "<refresh token>"}
```

The response has `access_token` (or `accessToken`). It can also have a new `refresh_token`.

**Token selection rule.** Before each API call, the agent selects the access token in this order:

1. The cached access token, if it expires in more than 120 seconds.
2. The app's current access token from `sand-secrets.json`, if it expires in more than 120 seconds.
3. A refreshed token from `/oauth/token`.

Rule 2 is new. The bridge does not have it. A refresh can make the app's stored refresh token invalid, if the server rotates refresh tokens. Then the desktop app could sign me out. Rule 2 makes refreshes rare while the app runs. Phase 3 must test whether a refresh signs out the app.

**Retry rule.** If an API call returns HTTP 401, the agent discards the cached access token and retries once.

**Logging rule.** The agent never writes a token, a refresh token or a full `authorization` header to a log or to stdout.

### 4.3 Transport

The agent sends HTTPS POST requests with JSON bodies. It does not need streaming or WebSocket for text chat.

The transport is one procedure:

```
http_post :: proc(url: string, headers: []Header, body: []byte) -> (status: int, resp: []byte, err: Error)
```

The first implementation uses `core:net` for TCP and `core:crypto/tls` for TLS. It implements a minimal HTTP/1.1 client:

- `Connection: close`, one request per connection. Reuse is an optimisation for later.
- `Content-Length` on requests.
- Responses with `Content-Length` or `Transfer-Encoding: chunked`.
- No `Accept-Encoding` header, so that responses are not compressed.
- A timeout of 30 seconds per request.
- A response size limit of 4 MiB.

Gate D1, answered 2026-12-04 with Odin `dev-2026-12`: `core:crypto/tls` connects to `api2.cursor.sh` (TLS 1.3, `TLS_AES_128_GCM_SHA256`) and verifies the certificate. A wrong root fails with `Unknown_Ca`. A wrong host name fails with `Bad_Certificate`. `vendor:curl` is no longer planned. `just tls-check` repeats the test.

Limits of `core:crypto/tls` that apply here:

- TLS 1.3 only. A server that drops to TLS 1.2 fails with `Unexpected_Message`.
- The socket must be blocking. This fits section 4.10.

### 4.4 Backend API

All calls are `POST https://api2.cursor.sh/aiserver.v1.GrokBotService/<Method>`. The body is JSON. The response is JSON.

**Headers** (source: `grokbot-acp.mjs` lines 136 to 147):

| Header | Value |
|---|---|
| `content-type` | `application/json` |
| `connect-protocol-version` | `1` |
| `authorization` | `Bearer <access token>` |
| `user-agent` | `Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Sand/<version> Safari/537.36` |
| `x-cursor-client-type` | `sand` |
| `x-cursor-client-version` | `<version>` |
| `x-cursor-client-os` | `linux` |
| `x-sand-box-namespace` | `prod` |
| `x-cursor-checksum` | see below |
| `x-ghost-mode` | `false` |
| `x-request-id` | a new UUID v4 for each request |

`<version>` is `appVersion` from `~/.config/Grok Bot/desktop-status.json` (today: `1.6.0`). The bridge hardcodes `1.1.0`. The gbot source says that the backend rejects client versions that it considers outdated. If the file is missing, use `1.1.0`.

**Checksum.** The checksum changes about every 16.7 minutes.

1. `t = floor(now_ms / 1_000_000)`.
2. Write `t` as 6 bytes, big-endian.
3. Set `key = 165`. For `i` from 0 to 5: `b[i] = ((b[i] XOR key) + i) mod 256`, then `key = b[i]`.
4. Encode the 6 bytes as base64url without padding (8 characters).
5. Append the machine id.

Test vector. At `2026-12-04T12:00:00Z`, `now_ms = 1796385600000` and `t = 1796385`. The bytes of `t` are `00 00 00 1b 69 21`. After step 3 they are `a5 a6 a8 b6 e3 c7`. The base64url text is `paaotuPH`. The header value is `paaotuPH<machine id>`.

**Methods used:**

| Method | Request body | Response fields used |
|---|---|---|
| `ListGrokBotAgents` | `{includeTeamAgents: true}` | `agents[].agentId`, `agents[].name` |
| `ListGrokBotTranscriptEntries` | `{agentId, limit}` | `entries[].seq` (int64 as a string), `entries[].entryId`, `entries[].body` (base64 of a JSON object) |
| `SendGrokBotUserMessage` | `{agentId, messageId, text, sentAtMs, source: "DESKTOP", initiator: "USER"}` | `dispatched`, `refusal` |
| `GetGrokBotSendStatus` | `{agentId, messageId}` | `status`, `rejectionCode` |
| `ResolveGrokBotLocalToolPermission` | `{agentId, entryId, requestId, resolution}` | `dispatched`, `refusal` |
| `ResolveGrokBotAutoReviewApproval` | `{agentId, requestId, resolution, approvalPlatform: "desktop", approvedCommand?}` | `dispatched`, `refusal` |
| `SubmitGrokBotUserForm` | `{agentId, entryId, values, platform: "DESKTOP"}` | `accepted`, `refusal` |
| `DismissGrokBotUserForm` | `{agentId, entryId, mode: "DISMISSED", platform: "DESKTOP"}` | `accepted`, `refusal` |
| `RespondGrokBotWidget` | `{agentId, entryId, value}` | `accepted`, `refusal` |

Notes:

- `messageId` is a new UUID v4. The agent keeps it to ask for the send status.
- `sentAtMs` is a string that contains the time in milliseconds.
- `seq` values can be larger than 2^53. Parse them as `i64`, not as floating point.
- Do not rely on the order of `entries`. Sort by `seq`.

### 4.5 Transcript entries

Each entry `body` decodes to a JSON object. The agent uses these fields:

| Field | Meaning |
|---|---|
| `id` | Entry id. Use it as the de-duplication key. If it is missing, use `seq`. |
| `kind` | `send-message` (a structured message) or `message` (a plain chat message). Other kinds are ignored. |
| `timestampMs` | Creation time. |
| `role`, `content`, `isStreaming` | For `kind: message`. |
| `message` | For `kind: send-message`. Has a `type` and type-specific fields. |
| `respondedValue`, `widgetDismissed`, `formResolution` | State of a widget or a form after an answer. |

**Rendering rules.** The agent turns each message into Markdown text.

| `message.type` | Rendered text |
|---|---|
| `text` | `content`, then one line per card in `cards.items[]` |
| `attachment` | `[<file_name>](<url>)` |
| `widget` | The prompt, then the options as a numbered list |
| `user-form` | The form title, then one line per field label |
| `visualization`, `factory` | Title and URL |
| `email-draft` | To, subject and body |
| `slack-draft`, `meeting-chat-draft`, `imessage-draft` | Draft body |
| `calendar-event` | Event subject |
| `local-tool-permission`, `auto-review-approval` | A one-line summary. The interaction itself goes through section 4.7. |
| `permission-request`, `secret-request`, `cursor-agent`, `phone-call` | A one-line summary and "Open the desktop app to handle this." |
| Any other type | `[<type>] <title>` |

### 4.6 Turn model

The Grok Bot API has no "turn finished" signal. The agent decides when a turn ends with the rules below. They come from the bridge (lines 939 to 1134).

**Constants:**

| Name | Value |
|---|---|
| Poll interval | 3 s |
| Turn timeout | 10 min |
| Quiet grace | 15 s |
| Clock tolerance | 5 s |
| Poll page size | 20 entries |

**Steps:**

1. Read the latest entry (`limit: 1`). Its `seq` is the baseline.
2. Send the message (`SendGrokBotUserMessage`). If `dispatched` is `false`, end the turn with `stopReason: refusal`.
3. Every 3 seconds, until the turn timeout:
   1. If the client cancelled the turn, end it with `stopReason: cancelled`.
   2. Read the send status. `GROK_BOT_SEND_STATUS_ACCEPTED` sets *accepted*. A status that contains `REJECT` ends the turn with `stopReason: refusal`.
   3. Read 20 entries. Keep the entries with `seq` greater than the baseline. Sort them by `seq`.
   4. For each entry not already sent to the client:
      - `kind: send-message` with a `timestampMs` not older than `sentAt - 5 s`: send its rendered text. Set *complete*, unless the entry starts an interaction (section 4.7).
      - `kind: message`, `role` not `user`, `isStreaming: false`, non-empty `content`, same timestamp rule: send the content. Set *complete*.
4. End the turn with `stopReason: end_turn` when all of these are true: *complete*, *accepted*, no open interaction, and 15 s without a new entry.
5. At the timeout: if an interaction is open, end with `end_turn` and a note. Otherwise end with `max_turn_requests`.

**Example.** I send "Summarise my inbox" at 10:00:00.

| Time | Event | Agent action |
|---|---|---|
| 10:00:00 | Baseline `seq` = 812. Send. | None |
| 10:00:03 | Status: not accepted yet. No new entries. | Wait |
| 10:00:06 | Status: accepted. Entry 813 is my own message (`role: user`). | Ignore 813 |
| 10:00:21 | Entry 814, `send-message`, type `text`. | Send its text. Set *complete*. |
| 10:00:36 | 15 s with no new entry. | End the turn: `end_turn` |

If entry 815 arrives at 10:00:40, it arrives after the turn. Section 4.8 handles it.

Known limit: if more than 20 new entries arrive within 3 seconds, the agent misses some. I do not know if the API supports paging. This is open question Q4.

### 4.7 Interactive entries

Some entries ask me to decide. The agent shows them through ACP requests to the client, then sends my answer to the backend.

| Entry | Condition | ACP request to the client | Answer to the backend |
|---|---|---|---|
| `local-tool-permission` | `ask.status == "pending"` and `ask.requestId` set | `session/request_permission`. Options: allow once, always (only if `ask.standingGrant.kind == "offered"`), deny. | `ResolveGrokBotLocalToolPermission`, `resolution`: `ALLOW_ONCE`, `ALWAYS` or `DENY` |
| `auto-review-approval` | `approval.status == "pending"` and `approval.requestId` set | `session/request_permission`. Options: allow once, always, deny. | `ResolveGrokBotAutoReviewApproval`, `resolution`: `APPROVED`, `ALWAYS` or `DENIED`. Add `approvedCommand` when not denied. |
| `user-form` | `formResolution` is null | `elicitation/create` with a JSON schema made from the fields | `SubmitGrokBotUserForm`, or `DismissGrokBotUserForm` if I cancel |
| `widget` | `widget.prompt` set, options present, not yet answered | `session/request_permission`, one option per choice | `RespondGrokBotWidget` with the chosen value |

**Form schema rule.** Each form field becomes one schema property. The key is `field.id`, or `field.name` if `id` is missing.

- A field with `options` becomes a `string` with an `enum`.
- A field of type `boolean` or `checkbox` becomes a `boolean`.
- Any other field becomes a `string`. `placeholder` becomes the `description`.
- `required` fields go into the schema's `required` list.

Example. This form request:

```json
{"title": "Book a table",
 "fields": [{"id": "people", "label": "Guests", "options": ["2", "4"], "required": true},
            {"id": "notes", "label": "Notes", "placeholder": "Allergies"}]}
```

becomes this schema:

```json
{"type": "object",
 "properties": {"people": {"type": "string", "title": "Guests", "enum": ["2", "4"]},
                "notes":  {"type": "string", "title": "Notes", "description": "Allergies"}},
 "required": ["people"]}
```

If the client did not declare the elicitation capability in `initialize`, the agent sends a text note instead: "A form is waiting. Open the desktop app to fill it in."

While an interaction is open, the turn stays open. When the entry shows a settled state (`respondedValue`, `widgetDismissed`, `formResolution`, or a status other than `pending`), the agent sets *complete*.

### 4.8 Updates outside a turn

This feature is new. The bridge does not have it.

Bots post messages when no turn is open: routine results, group chat messages, late replies. The agent polls each bound session every 30 seconds when no turn is open. It sends new entries to the client as `session/update` notifications.

The ACP specification describes `session/update` during a prompt turn. My own client accepts it at any time. Another ACP client can ignore these notifications. That is acceptable.

Rate limits are unknown (open question Q3). The 30-second interval is a first guess.

### 4.9 ACP interface

The agent implements ACP protocol version 1, as JSON-RPC 2.0 messages, one per line.

**From the client to the agent:**

| Method | Behaviour |
|---|---|
| `initialize` | Returns `protocolVersion: 1`, `agentInfo`, and `agentCapabilities: {loadSession: true, promptCapabilities: {image: false, audio: false, embeddedContext: true}, sessionCapabilities: {resume: {}}}`, `authMethods: []`. Records the client's `elicitation` capability. |
| `authenticate` | Returns `{}`. |
| `session/new` | Binds a new session to a bot: the `GROKBOT_AGENT` bot (name or id), or the first bot. Returns `sessionId` (`gb-<uuid>`) and a config option `model` (name "Bot") that lists all bots. Then sends `available_commands_update`. |
| `session/set_config_option` | `configId: "model"` binds the session to another bot. |
| `session/set_model` | Same as above, for clients that use this method. |
| `session/prompt` | Runs a turn (section 4.6). Only `text` prompt blocks are used. |
| `session/cancel` | Notification. Ends the open turn with `cancelled`. |
| `session/resume` | Restores the session to bot binding from the bindings file. |
| `session/load` | New, not in the bridge. Replays the last 50 transcript entries of the bound bot as `session/update` notifications, then returns. |
| Any other method | Error `-32601`. |

**From the agent to the client:**

| Method | Use |
|---|---|
| `session/update` | `agent_message_chunk` with text content, and `available_commands_update` |
| `session/request_permission` | Approvals and widgets (section 4.7) |
| `elicitation/create` | Forms (section 4.7) |

**Session bindings** are stored in `~/.local/state/grokbot-acp/sessions.json`, mode `0600`. The file maps each `sessionId` to an `agentId`.

### 4.10 Concurrency model

The agent runs on one thread, with no async runtime.

- The main loop waits on stdin with `poll()`. The timeout is the time until the next scheduled tick.
- Each open turn is a state machine. A tick advances it by one poll (section 4.6).
- Requests from the agent to the client (permission, elicitation) wait in a table keyed by JSON-RPC id. The response from the client resumes the related turn.
- `session/cancel` sets a flag. The next tick of that turn reads it.
- Only the main loop writes to stdout.

HTTP calls block the loop for their duration. This is acceptable for one user.

### 4.11 Configuration

| Variable | Default | Meaning |
|---|---|---|
| `GROKBOT_AGENT` | First bot | Bot name or id for new sessions |
| `GROKBOT_CLIENT_VERSION` | From `desktop-status.json`, else `1.1.0` | Value of the version headers |
| `GROKBOT_LOG` | `~/.local/state/grokbot-acp/agent.log` | Log file path |
| `GROKBOT_DEBUG` | off | Logs each poll (never tokens) |

### 4.12 Command-line interface

The binary also has commands for development and debugging:

| Command | Output |
|---|---|
| `grokbot-acp login` | The active account key and the access token expiry. Never the token. |
| `grokbot-acp bots` | The bot list: id and name. |
| `grokbot-acp tail <bot> [n]` | The last `n` rendered entries. |
| `grokbot-acp send <bot> <text>` | Runs one turn and prints the rendered replies. |
| `grokbot-acp` (no argument) | Runs as an ACP agent on stdin and stdout. |

## 5. Terminal client (`agent-tui`)

### 5.1 Overview

`agent-tui` is an ACP client. It starts the agents, shows their sessions, sends my prompts, and renders their updates. It knows nothing about Grok Bot or Claude Code specifically. Each backend is a line in its configuration.

### 5.2 Agent configuration

`~/.config/agent-tui/agents.ini` lists the agents:

```ini
[grokbot]
command = grokbot-acp
label   = Grok Bot

[claude]
command = <decided in section 7>
label   = Claude Code
```

The client starts each agent once, when I first open one of its sessions.

### 5.3 Layout

```
┌ Sessions ─────────┬ Grok Bot · Inbox bot ───────────────────────────┐
│ Grok Bot          │ you   Summarise my inbox                        │
│ ● Inbox bot     2 │ bot   3 new emails. Invoice from ...            │
│   Research bot    │                                                 │
│ Claude Code       │ ┌ Approval ──────────────────────────────────┐ │
│   ~/code/foo      │ │ Run: send_email to accounting@...          │ │
│   /etc/nixos      │ │ [a] allow once  [A] always  [d] deny       │ │
│                   │ └────────────────────────────────────────────┘ │
├───────────────────┴─────────────────────────────────────────────────┤
│ > _                                                                 │
└ grokbot: connected · claude: idle ──────────────────────────────────┘
```

- The left pane lists sessions, grouped by agent. A number shows unread messages.
- The main pane shows the transcript of the selected session.
- A dialog shows permission requests and forms.
- The input line is at the bottom. It accepts multi-line text.
- The status line shows the state of each agent process.

### 5.4 Rendering rules

| ACP update | Rendering |
|---|---|
| `agent_message_chunk` | Markdown subset: headings, bold, italic, inline code, code blocks, lists, links, tables |
| `user_message_chunk` | My messages, during `session/load` replays |
| `tool_call`, `tool_call_update` | A one-line block with the title and status. It expands to show input, output and diffs. |
| `plan` | A checklist |
| `available_commands_update` | Completion for `/` commands in the input line |

**Sanitising rule.** Text from an agent can contain terminal control sequences. The client removes all C0 and C1 control characters except newline and tab, and all escape sequences, before it renders the text. A bot message must never change the terminal state.

### 5.5 Terminal handling

- Raw mode with `termios`, the alternate screen, and a restore on exit and on crash signals.
- 24-bit colour. The default theme uses the Earl Grey palette that already colours foot and Jay (`home/earl-grey.nix`).
- Bracketed paste.
- Redraw on `SIGWINCH`.
- Unicode width for CJK text and emoji.

### 5.6 Keys

To decide (open question Q6). The keys must cover: move between sessions, scroll the transcript, focus the input, send, cancel the turn, and answer a dialog.

### 5.7 Notifications

When a session that is not visible gets a new message, the client increments its unread count. A desktop notification is optional. It can use the terminal's OSC 777 notification sequence, so it needs no D-Bus library. foot must be checked for support of this sequence.

## 6. Technical constraints

| Constraint | Detail |
|---|---|
| Language | Odin |
| Odin version | `dev-2026-12` or later. `core:crypto/tls` verifies server certificates since 2026-11-28. nixpkgs has `dev-2026-11a`, so the Nix build needs an override. |
| Odin packages | `core:net`, `core:crypto/tls`, `core:crypto/aes` (ECB only, CBC done by hand), `core:crypto/pbkdf2`, `core:encoding/json`, `core:encoding/base64`, `core:encoding/uuid`, `core:sys/posix` |
| C libraries | None. Gate D1 passed, so the `vendor:curl` fallback is not needed (section 4.3). |
| Platform | Linux (NixOS), terminal foot |
| Packaging | A Nix derivation, added through Home Manager in `/etc/nixos/home/` |

## 7. Claude Code integration (decision deferred)

The decision comes after the Grok Bot agent works. These are the options and what I know today.

| Option | Dependencies | Homogeneity | Claude Code features kept | Stability |
|---|---|---|---|---|
| A. `agentclientprotocol/claude-agent-acp` | Node, Claude Agent SDK | Full | Harness: tools, CLAUDE.md, skills, MCP, permissions | Good. The SDK is official. |
| B. My own Odin ACP adapter over `claude -p` stream-json | None | Full | Same as A | Low. The stream-json schema is not officially documented. Pin the Claude Code version. |
| C. Interactive `claude` in a PTY pane | None, but I must write a terminal emulator | Partial: same frame, Claude Code's own UI inside | All, including slash commands and plan mode | Good |
| D. A Grok Bot pane inside Claude Code (a Claude Code mod) | Depends on the mod API | Partial | All | Unknown. Not evaluated. |

Facts that apply to all options (source: code.claude.com, read 2026-12-04):

- The headless command is `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages`.
- `claude -p` uses my subscription login if `ANTHROPIC_API_KEY` is not set and `--bare` is not used. The docs say that `--bare` "will become the default for `-p` in a future release". Bare mode never reads the subscription login.
- Session files are in `~/.claude/projects/<project>/<session-id>.jsonl`. The docs say: "The entry format is internal to Claude Code and changes between versions." A session can be resumed by id with `--resume`, from interactive or headless mode.
- In `-p` mode, tool calls that need approval are denied, unless a `PermissionRequest` hook or `--permission-prompt-tool` approves them. The Agent SDK has a `canUseTool` callback.

Decision criteria, in priority order: dependencies, the Claude Code features that I use every day, homogeneity, stability.

## 8. Security

- Token files have mode `0600`. Their directories have mode `0700`.
- No token appears in logs, stdout, command output or error messages.
- The client removes control sequences from all agent text (section 5.4).
- The agent never runs a tool on my machine for a bot. It only carries messages and answers.
- My `v10` token storage uses a fixed, public password. Any process that runs as my user can read the Grok Bot token. This is the desktop app's choice. This project does not make it worse.

## 9. Risks

| Risk | Effect | Mitigation |
|---|---|---|
| The private Grok Bot API changes | The agent stops working | Watch the gbot and bridge changelogs. Keep API calls in one file. |
| Terms of service: a GitHub issue reports that Cursor's terms (section 1.5) forbid reverse engineering. I did not read the terms. | Account action | Personal use only. No distribution. |
| A token refresh signs out the desktop app | I must log in again | Token selection rule 2 (section 4.2). Test in phase 3. |
| `core:crypto/tls` is new, and supports TLS 1.3 only | Handshake or certificate errors after an Odin or server change | Gate D1 passed (section 4.3). Run `just tls-check` after each Odin bump. Fallback: `vendor:curl` behind `http_post`. |
| Unknown rate limits | HTTP 429 or a blocked account | Poll slowly outside turns. Back off on 429. |
| The turn heuristic ends a turn too early | Late replies | Section 4.8 shows them anyway. |
| Anthropic policy on subscription login in third-party products | Option A or B is not allowed for distribution | Personal use only. |

## 10. Open questions

| # | Question | How to answer |
|---|---|---|
| Q1 | Is `cursor-machine-id` plaintext? | Phase 1: inspect the value. |
| Q2 | Does a token refresh sign out the desktop app? | Phase 3 test. |
| Q3 | What are the rate limits of `GrokBotService`? | Watch for 429 responses. Ask in the gbot issues. |
| Q4 | Does `ListGrokBotTranscriptEntries` support paging (a cursor or a `beforeSeq`)? | Read the gbot source. Test parameters. |
| Q5 | How do bot threads (`getAgentThread` with `rootId` in gbot) map to ACP sessions? | Phase 7. |
| Q6 | Keys: Helix-style modal keys, or plain keys? | Decide in phase 8. |
| Q7 | Own cell renderer, or `vendor:microui` with a keyboard-navigation fork rendered to terminal cells? | Spike in phase 8. |
| Q8 | Which Claude Code option (section 7)? | Phase 10. |

## 11. References

- Grok Bot ACP bridge (port source): https://github.com/CallMeHFK/grokbot-t3-bridge
- gbot CLI (second API source): https://github.com/ScriptedAlchemy/grok-bot-cli
- Research issue on Grok Bot access: https://github.com/tannerpolley/t3code/issues/485
- Grok Bot docs: https://docs.grok.com/grok-bot/
- Agent Client Protocol: https://github.com/agentclientprotocol/agent-client-protocol
- Claude Code ACP adapter: https://github.com/agentclientprotocol/claude-agent-acp
- Toad, an existing ACP TUI (test client): https://github.com/batrachianai/toad
- Claude Code headless mode: https://code.claude.com/docs/en/headless.md
- Claude Code CLI reference: https://code.claude.com/docs/en/cli-reference.md
- Claude Code sessions: https://code.claude.com/docs/en/sessions.md
- Claude Code authentication: https://code.claude.com/docs/en/authentication.md
- Odin TLS client: https://github.com/odin-lang/Odin/tree/master/core/crypto/tls
