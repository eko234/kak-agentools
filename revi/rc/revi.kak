# revi: a git-status-driven review list, integrated with divi.
#
# Lists changed, untracked, and deleted files for the current buffer's
# git repo, in a list buffer. Defaults to comparing against HEAD (plain
# `git status --porcelain`), but takes an optional ref so it can double
# as a code-review tool against a branch an agent committed to, e.g.
# `:revi main` to see everything that differs from main. Press <ret> or
# click a line to act on it:
#   - a changed file opens (-existing), jumps to the first diff hunk,
#     and enables divi (diff-view) there, against the same ref
#   - an untracked file just opens (-existing) -- there's no ref
#     version to diff against
#   - a deleted file does nothing but report that it was deleted --
#     there's no file left to open
#
# Commands:
#   revi [<ref>] - build/refresh the review list (default HEAD) and open it

require-module jump

declare-option -docstring "path to the revi list file (default: ~/.cache/kak-revi-list)" \
    str revi_list_file ""
declare-option -hidden str revi_toplevel
declare-option -hidden str revi_ref

declare-option -docstring "face for the changed-files status prefix in the revi list" \
    str revi_face_changed "yellow"
declare-option -docstring "face for the untracked-files status prefix in the revi list" \
    str revi_face_untracked "cyan"
declare-option -docstring "face for the deleted-files status prefix in the revi list" \
    str revi_face_deleted "red"

define-command revi -params 0..1 -docstring "revi [<ref>]: review changed/untracked/deleted files against <ref> (default HEAD)" %{
    evaluate-commands %sh{
        ref=${1:-HEAD}
        list=${kak_opt_revi_list_file:-$HOME/.cache/kak-revi-list}
        mkdir -p "$(dirname "$list")"

        dir=$(dirname "$kak_buffile" 2>/dev/null)
        [ -d "$dir" ] || dir=$PWD
        cd "$dir" 2>/dev/null || { printf 'fail %%{revi: cannot resolve a directory to check}\n'; exit; }
        if ! toplevel=$(git rev-parse --show-toplevel 2>/dev/null); then
            printf 'fail %%{revi: not inside a git repository}\n'
            exit
        fi
        if ! git -C "$toplevel" rev-parse --verify --quiet "${ref}^{commit}" >/dev/null; then
            printf 'fail %%{revi: no such ref: %s}\n' "$ref"
            exit
        fi

        # Stream git's output straight to temp files instead of capturing it
        # into shell variables: `var=$(...)` holds the whole thing in memory,
        # and every subsequent `printf '%s' "$var" | grep` re-forks and
        # re-copies that same string via argv. On a repo with a large or
        # messy working tree that compounds fast. Grepping from files keeps
        # this at git's own (much saner) memory footprint.
        status_file=$(mktemp)
        diff_file=""
        trap 'rm -f "$status_file" "$diff_file"' EXIT

        git -C "$toplevel" status --porcelain > "$status_file"

        if [ "$ref" != "HEAD" ]; then
            diff_file=$(mktemp)
            git -C "$toplevel" diff --no-color --no-ext-diff --no-renames --name-status "$ref" -- > "$diff_file"
        fi

        {
            echo "# Changed  (vs $ref)  (<ret>/click: open + jump to first hunk + divi)"
            if [ "$ref" = "HEAD" ]; then
                grep -v '^??' "$status_file" | grep -E -v '^.D|^D.'
            else
                awk -F'\t' 'NF==2 && $1!="D"{print " M " $2}' "$diff_file"
            fi
            echo
            echo "# Untracked  (<ret>/click: open, no diff)"
            grep '^??' "$status_file"
            echo
            echo "# Deleted  (vs $ref)  (nothing to open)"
            if [ "$ref" = "HEAD" ]; then
                grep -E '^.D|^D.' "$status_file"
            else
                awk -F'\t' 'NF==2 && $1=="D"{print " D " $2}' "$diff_file"
            fi
        } > "$list"

        escaped=$(printf '%s' "$list" | sed "s/'/''/g")
        escaped_top=$(printf '%s' "$toplevel" | sed "s/'/''/g")
        escaped_ref=$(printf '%s' "$ref" | sed "s/'/''/g")
        printf "edit! -- '%s'\nset-option buffer filetype revi\nset-option buffer revi_toplevel '%s'\nset-option buffer revi_ref '%s'\n" "$escaped" "$escaped_top" "$escaped_ref"
    }
}

define-command -hidden revi-open-line %{
    evaluate-commands -save-regs a %{
        evaluate-commands -draft %{
            execute-keys 'xs^(.*)<ret>'
            set-register a %reg{1}
        }
        evaluate-commands -try-client %opt{jumpclient} %sh{
            line=$(printf '%s' "$kak_reg_a")
            case "$line" in
                ''|'#'*) exit ;;
            esac

            status=$(printf '%s' "$line" | cut -c1-2)
            rest=$(printf '%s' "$line" | cut -c4-)
            case "$rest" in
                *" -> "*) path=${rest#*" -> "} ;;
                *) path=$rest ;;
            esac

            case "$status" in
                *D*)
                    esc=$(printf '%s' "$path" | sed "s/'/''/g")
                    printf "echo -- 'revi: %s was deleted, nothing to open'\n" "$esc"
                    exit
                    ;;
            esac

            toplevel=$kak_opt_revi_toplevel
            ref=${kak_opt_revi_ref:-HEAD}
            abs="$toplevel/$path"
            escaped=$(printf '%s' "$abs" | sed "s/'/''/g")
            escaped_ref=$(printf '%s' "$ref" | sed "s/'/''/g")

            if [ "$status" = "??" ]; then
                printf "try %%{ edit -existing -- '%s' }\n" "$escaped"
            else
                first_line=$(git -C "$toplevel" diff --no-color --no-ext-diff -U0 "$ref" -- "$path" 2>/dev/null | awk '
                    /^@@/{
                        for (i = 1; i <= NF; i++) {
                            if ($i ~ /^\+[0-9]/) {
                                sub(/^\+/, "", $i)
                                split($i, a, ",")
                                print a[1]
                                exit
                            }
                        }
                    }')
                if [ -n "$first_line" ]; then
                    printf "try %%{ edit -existing -- '%s'; select %s.1,%s.1; diff-view '%s' }\n" "$escaped" "$first_line" "$first_line" "$escaped_ref"
                else
                    printf "try %%{ edit -existing -- '%s'; diff-view '%s' }\n" "$escaped" "$escaped_ref"
                fi
            fi
        }
        try %{ focus %opt{jumpclient} }
    }
}

hook -group revi-highlight global WinSetOption filetype=revi %{
    hook buffer -group revi-hooks NormalKey <ret> revi-open-line

    add-highlighter window/revi group
    add-highlighter window/revi/ regex '^#[^\n]*' 0:comment
    add-highlighter window/revi/ regex '^\?\?' %exp{0:%opt{revi_face_untracked}}
    add-highlighter window/revi/ regex '^(?:[^\n]D|D[^\n])' %exp{0:%opt{revi_face_deleted}}
    add-highlighter window/revi/ regex '^(?!\?\?)(?![^\n]D)(?!D[^\n])(?!#)[^\n][^\n]' %exp{0:%opt{revi_face_changed}}

    # Mouse support isn't guaranteed everywhere (e.g. some headless/test
    # UIs reject <mouse:left> outright) -- keep that failure from
    # swallowing everything declared after it in this hook.
    try %{ map buffer normal <mouse:left> '<mouse:left>:revi-open-line<ret>' -docstring 'Open file and show diff' }

    hook -once -always window WinSetOption filetype=.* %{
        remove-hooks buffer revi-hooks
        try %{ unmap buffer normal <mouse:left> '<mouse:left>:revi-open-line<ret>' }
        remove-highlighter window/revi
    }
}
