# con-text: a lightweight breadcrumb trail while exploring a codebase.
#
# context-add logs the current cursor position (or selection's line
# range) together with a comment you give it, as a plain
# "file:line: comment" entry in a log file. context-show opens that log
# so far as a buffer, to copy-paste out. context-start clears it and
# starts fresh.
#
# Virtual/ghost text (e.g. divi's deleted-line ghost text) has no real
# buffer coordinate of its own, so a comment logged while looking at one
# can only record the real line it's anchored to, not a reference to the
# ghost content itself — there's no general way around that.
#
# Commands:
#   context-start          - clear the context log and start fresh
#   context-add <comment>  - log the current position/selection with a comment
#   context-show           - open the context log as a buffer

declare-option -docstring "path to the context log file (default: ~/.cache/kak-context-log)" \
    str context_log_file ""

define-command context-start -docstring "context-start: clear the context log and start fresh" %{
    nop %sh{
        file=${kak_opt_context_log_file:-$HOME/.cache/kak-context-log}
        mkdir -p "$(dirname "$file")"
        : > "$file"
    }
}

define-command -params 1.. context-add -docstring "context-add <comment>: log the current position/selection with a comment" %{
    nop %sh{
        file=${kak_opt_context_log_file:-$HOME/.cache/kak-context-log}
        mkdir -p "$(dirname "$file")"

        loc=${kak_buffile:-$kak_bufname}

        anchor=${kak_selection_desc%%,*}
        cursor=${kak_selection_desc#*,}
        aline=${anchor%%.*}
        cline=${cursor%%.*}
        if [ "$aline" -le "$cline" ]; then start=$aline; end=$cline; else start=$cline; end=$aline; fi
        if [ "$start" = "$end" ]; then pos=$start; else pos="$start-$end"; fi

        printf '%s:%s: %s\n' "$loc" "$pos" "$*" >> "$file"
    }
}

define-command context-show -docstring "context-show: open the context log" %{
    evaluate-commands %sh{
        file=${kak_opt_context_log_file:-$HOME/.cache/kak-context-log}
        mkdir -p "$(dirname "$file")"
        touch "$file"
        escaped=$(printf '%s' "$file" | sed "s/'/''/g")
        printf "edit! -- '%s'\n" "$escaped"
    }
}
