# kak-agentools

Small kakoune plugins for working alongside coding agents. Each lives in
its own directory with its own README. Most are independent; `revi`
is the one exception, built directly on top of `divi`.

- [`divi/`](divi/) — inline git diff view in the buffer you're editing
  (`diff-view`), plus a one-shot `diff-view-file <path>` an agent or
  external tool can call directly to open a changed file and show its
  diff, with no kakoune-side list/queue mechanism required.
- [`revi/`](revi/) — a review list built from `git status --porcelain`
  (changed / untracked / deleted), wired into `divi`: press `<ret>` on a
  changed file and it opens, jumps to the first diff hunk, and shows the
  diff right there.
- [`cck/`](cck/) — a small daemon bridging kakoune to the `claude` CLI in
  headless print mode, so you can chat with Claude Code from inside
  kakoune (`:cck <message>`).
- [`con-text/`](con-text/) — a lightweight breadcrumb trail while
  exploring a codebase: log the current position/selection plus a
  comment (`context-add <comment>`), then pull up everything logged so
  far to copy-paste out (`context-show`).
