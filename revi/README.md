# revi — a review list for `git status`, wired to divi

`git diff`/`git status` directly in a terminal works, but it's not as
navigable or compact as flipping through a list and landing right on
the first change. `revi` builds that list and wires each entry straight
into [`divi`](../divi/)'s inline diff view.

## Usage

```
:revi
```

opens a list of three sections, built from `git status --porcelain`:

```
# Changed  (<ret>/click: open + jump to first hunk + divi)
 M src/mommy_tools/cli.py
 M src/mommy_tools/assets.py

# Untracked  (<ret>/click: open, no diff)
?? config/flows/new_flow.yaml

# Deleted  (nothing to open)
 D old_module.py
```

Press `<ret>` or click a line:

- **Changed** — opens the file (`-existing`), jumps the cursor to the
  first diff hunk, and runs `diff-view` there.
- **Untracked** — just opens the file. There's no `HEAD` version to
  diff a new file against, so `diff-view` isn't run.
- **Deleted** — does nothing but report that it was deleted; there's no
  file left on disk to open.

Re-run `:revi` any time to refresh the list against the current
`git status`.

## Configuration

```
set-option global revi_list_file ~/.cache/kak-revi-list
```

(that's the default).
