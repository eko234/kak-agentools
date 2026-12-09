# cck — Claude Code, from inside kakoune

A small daemon that lets kakoune talk to the `claude` CLI in headless print
mode, instead of calling the Anthropic API directly. Claude Code owns the
agent loop, context management, and tool execution; `cck` just bridges
kakoune's fifo/socket protocol to it. Chat-only, deliberately: Claude can't
pop menus, prompts, or any other widget into your editor — it just replies
in the chat buffer, same as any other conversation.

## Pieces

- `main.go` → the daemon. Listens on a TCP port for a small
  `out:<fifo>;ses:<session>;pwd:<dir>;in:<message>` wire protocol, keeps a
  `kakoune session -> claude session_id` map so `--resume` continues the
  conversation across messages, and shells out to `claude -p` for every
  message.
- `rc/cck.kak` → the kakoune-side `cck`/`cck-clear`/`cck-sessions`/
  `cck-attach`/`cck-tui` commands.

## Setup

1. Authenticate the `claude` CLI once (`claude auth login`, or export
   `ANTHROPIC_API_KEY`).
2. Run the daemon (defaults to port 6970):
   ```
   make run
   ```
3. In your `kakrc`:
   ```
   source "%val{config}/autoload/cck/rc/cck.kak"
   ```
4. From kakoune: `:cck explain this function` (attaches the current
   selection automatically if there is one), `:cck-clear` to drop the
   session and start over. If the daemon isn't running, `cck` reports that
   directly in the chat buffer instead of just sitting there.

## Permissions

The daemon runs `claude -p` with `--dangerously-skip-permissions` (the
`--permission-mode dontAsk` line a few lines above it in `main.go` is
disabled) — full access to `claude`'s normal built-in tools (bash, file
read/write/edit, etc.), unattended, with no prompt or allow-list gating any
of it. There used to be a small MCP server here (`cck-mcp`) giving Claude a
narrow, explicit set of kakoune-specific tools instead of blanket shell/file
access, but it's been removed (unused) — worth knowing that removing it
didn't make this *more* permissive, since the built-in tools were already
running unattended via the skip-permissions flag regardless of the MCP
allow-list. If you want it properly locked down, swap
`--dangerously-skip-permissions` back out for `--permission-mode dontAsk`
and test from there.

## Other sessions in flight

- `cck-sessions` lists other known kakoune sessions talking to Claude Code.
- `cck-attach <name>` takes over another session's conversation (a handoff,
  not a fork — the other session stops being able to resume it).
- `cck-tui` escalates the current session's conversation into Claude's
  normal interactive TUI in a popup, for anything that genuinely needs a
  real terminal (an OAuth flow, an interactive-only mode, etc).
