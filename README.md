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

## Install

Each plugin is just a `.kak` file under its own `rc/` directory, so
dropping the whole repo (or any one plugin's directory) anywhere under
your `autoload/` works with no further wiring.

With [kak-bundle](https://codeberg.org/jdugan6240/kak-bundle), the
default loader already walks the whole repo for `*.kak` files
recursively, so a single line picks up every plugin here:

```kak
bundle kak-agentools https://github.com/eko234/kak-agentools
```

If you only want some of them, use `bundle-customload` instead and
source just the ones you want, e.g.:

```kak
bundle-customload kak-agentools https://github.com/eko234/kak-agentools %{
    source "%opt{bundle_path}/kak-agentools/divi/rc/divi.kak"
    source "%opt{bundle_path}/kak-agentools/revi/rc/revi.kak"
}
```
