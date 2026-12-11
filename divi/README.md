# divi — inline git diff view for kakoune

Shows a git diff directly in the buffer you're editing: added/modified
lines get a colored background in place, and deleted lines are shown as
virtual "ghost" strikethrough text inserted exactly where they were
removed — using Kakoune's `replace-ranges` highlighter, so nothing is
actually inserted into the real buffer content.

## Commands

- `diff-view [<ref>]` — show/refresh the inline diff for the current
  buffer against `<ref>` (default `HEAD`). Diffs the file as saved on
  disk, not unsaved edits.
- `diff-view-close` — remove the diff highlighting.
- `diff-view-next-hunk` / `diff-view-prev-hunk` — jump the cursor to the
  next/previous diff block, wrapping around the buffer. Unlike
  kakoune's built-in `git next-hunk`/`git prev-hunk` (which always diffs
  against HEAD/the index), these follow whatever blocks `diff-view`
  itself last highlighted — so they still make sense when you've run
  `diff-view` against an arbitrary ref. Bind them yourself, e.g.:
  ```
  map global normal <a-n> ':diff-view-next-hunk<ret>' -docstring 'next diff hunk'
  map global normal <a-p> ':diff-view-prev-hunk<ret>' -docstring 'prev diff hunk'
  ```
- `diff-view-file <path> [<ref>]` — open `<path>` and immediately show
  its diff, in one call. Meant for an agent or external tool to invoke
  directly, e.g.:
  ```
  kak -p <session> "diff-view-file /path/to/file.py"
  ```
  with no kakoune-side list/queue buffer required on the caller's part.

## Configuration

Three faces, one per kind of line, each a normal kakoune face spec (see
`:doc faces`):

```
set-option global diffview_face_added    'white,rgb:2f6f6f'
set-option global diffview_face_modified 'white,rgb:7a5c3a'
set-option global diffview_face_removed  'white,rgb:7a3a3a+s'
```

These are solid backgrounds with a flat contrasting foreground —
syntax highlighting underneath is fully overridden rather than blended,
since letting it show through read as a mess in some languages. If you'd
rather tint instead of override, use an `rgba:RRGGBBAA` background with
an unspecified (`default`) foreground instead; see `:doc faces` for the
alpha-blending rules.

## Install

Source `rc/divi.kak` from your kakrc, or drop it anywhere under your
`autoload/` directory (kakoune sources that recursively on startup).
