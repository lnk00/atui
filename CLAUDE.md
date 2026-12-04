# atui

Odin terminal UI for Grok Bots and Claude Code. Plan: docs/roadmap.md. Design: docs/spec.md.
Read the roadmap phase and the spec sections it cites before starting work.

## Workflow
- One branch per roadmap phase (`phase-N`), from `master`. Never commit to `master`.
- A phase is done when its exit test passes. Then push and open a PR. The description covers
  what changed, the evidence (test and gate results), how to verify, and what is left out.
- Never merge a PR. The repo owner merges, and the merge is the approval.
- Record gate decisions and answers to open questions in docs/spec.md. Record each phase
  result in docs/roadmap.md.

## Commands (inside `nix develop`)
- `just check`, `just build`, `just test`, `just tls-check`
- Packages import each other through the `atui` collection: `import "atui:shared/http"`.

## Hard rules (spec section 8)
- No C libraries.
- No token in logs, stdout, command output or error messages.
- Tests make no network calls.
