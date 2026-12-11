# con-text — a breadcrumb trail while exploring a codebase

Logs a position (or selection line range) in the current buffer together
with a comment you give it, as a plain `file:line: comment` entry in a
log file — so you can jump around a codebase leaving notes about what
you find, then pull the whole trail out at once to paste into a chat, a
PR description, or a prompt for an agent.

## Commands

- `context-flush` — clear the log and start fresh.
- `context-add <comment>` — log the current position (or selection's
  line range, if the selection spans more than one line) with the given
  comment.
- `context-show` — open the log so far as a buffer, to copy-paste out.

## Example

```
:context-flush
<navigate to a line> :context-add this signature grew a lot, check callers
<select a few lines> :context-add this whole block duplicates loader.py
:context-show
```

produces:

```
/path/to/file.py:166: this signature grew a lot, check callers
/path/to/file.py:58-67: this whole block duplicates loader.py
```

## A real limitation, not a bug

Virtual/ghost text (e.g. [`divi`](../divi/)'s deleted-line ghost text, or
any other highlighter-injected display content) has no real buffer
coordinate of its own — it's a display-time-only artifact, and the
cursor literally cannot land on it. A comment logged while looking at one
can only record the real line it's anchored to, not a reference to the
ghost content itself. There's no general way around this: each
highlighter owns its own private virtual-text state, so there's no
unified way to ask "what virtual content is near the cursor right now."

## Configuration

```
set-option global context_log_file ~/.cache/kak-context-log
```

(that's the default; override it if you want a different path, e.g. a
per-project log).
