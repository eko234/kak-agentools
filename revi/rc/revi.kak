# revi: a git-status-driven review list, integrated with divi.
#
# Lists changed, untracked, and deleted files (git status --porcelain)
# for the current buffer's git repo, in a list buffer. Press <ret> or
# click a line to act on it:
#   - a changed file opens (-existing), jumps to the first diff hunk,
#     and enables divi (diff-view) there
#   - an untracked file just opens (-existing) -- there's no HEAD
#     version to diff against
#   - a deleted file does nothing but report that it was deleted --
#     there's no file left to open
#
# Commands:
#   revi - build/refresh the review list and open it

require-module jump

declare-option -docstring "path to the revi list file (default: ~/.cache/kak-revi-list)" \
    str revi_list_file ""
declare-option -hidden str revi_toplevel

declare-option -docstring "face for the changed-files status prefix in the revi list" \
    str revi_face_changed "yellow"
declare-option -docstring "face for the untracked-files status prefix in the revi list" \
    str revi_face_untracked "cyan"
declare-option -docstring "face for the deleted-files status prefix in the revi list" \
    str revi_face_deleted "red"

define-command revi -docstring "revi: review changed/untracked/deleted files against git HEAD" %{
    evaluate-commands %sh{
        list=${kak_opt_revi_list_file:-$HOME/.cache/kak-revi-list}
        mkdir -p "$(dirname "$list")"

        dir=$(dirname "$kak_buffile" 2>/dev/null)
        [ -d "$dir" ] || dir=$PWD
        cd "$dir" 2>/dev/null || { printf 'fail %%{revi: cannot resolve a directory to check}\n'; exit; }
        if ! toplevel=$(git rev-parse --show-toplevel 2>/dev/null); then
            printf 'fail %%{revi: not inside a git repository}\n'
            exit
        fi

        status=$(git -C "$toplevel" status --porcelain)

        {
            echo "# Changed  (<ret>/click: open + jump to first hunk + divi)"
            printf '%s\n' "$status" | grep -v '^??' | grep -E -v '^.D|^D.'
            echo
            echo "# Untracked  (<ret>/click: open, no diff)"
            printf '%s\n' "$status" | grep '^??'
            echo
            echo "# Deleted  (nothing to open)"
            printf '%s\n' "$status" | grep -E '^.D|^D.'
        } > "$list"

        escaped=$(printf '%s' "$list" | sed "s/'/''/g")
        escaped_top=$(printf '%s' "$toplevel" | sed "s/'/''/g")
        printf "edit! -- '%s'\nset-option buffer filetype revi\nset-option buffer revi_toplevel '%s'\n" "$escaped" "$escaped_top"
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
            abs="$toplevel/$path"
            escaped=$(printf '%s' "$abs" | sed "s/'/''/g")

            if [ "$status" = "??" ]; then
                printf "try %%{ edit -existing -- '%s' }\n" "$escaped"
            else
                first_line=$(git -C "$toplevel" diff --no-color --no-ext-diff -U0 HEAD -- "$path" 2>/dev/null | awk '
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
                    printf "try %%{ edit -existing -- '%s'; select %s.1,%s.1; diff-view }\n" "$escaped" "$first_line" "$first_line"
                else
                    printf "try %%{ edit -existing -- '%s'; diff-view }\n" "$escaped"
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
