# divi: inline diff view against git for the current buffer.
#
# Colors added/changed lines in place (ranges highlighter) and shows
# removed lines as virtual ghost text at the point they were deleted
# (replace-ranges highlighter, using its empty-range insertion mode).
#
# Commands:
#   diff-view [<ref>]         - show/refresh the inline diff against <ref>
#                                (default HEAD) for the current buffer
#   diff-view-close            - hide it
#   diff-view-next-hunk        - jump to the next diff block (per diff-view's
#                                own hunks, not kakoune's built-in :git, which
#                                always diffs against HEAD/index)
#   diff-view-prev-hunk        - jump to the previous diff block
#   diff-view-file <path> [<ref>]
#                              - open <path> and immediately diff-view it;
#                                meant for an agent/tool to call directly
#                                (e.g. `kak -p <session> "diff-view-file ..."`)
#                                without needing any kakoune-side list buffer
#
# The face for each kind of line is a user-configurable option (full
# face-spec syntax, see `:doc faces`). Defaults are solid, muted
# backgrounds with a flat contrasting foreground (syntax highlighting
# underneath gets fully overridden rather than blended, since letting
# it show through read as a mess in some languages). Override in your
# kakrc, e.g.:
#   set-option global diffview_face_added    'white,rgb:2f6f6f'
#   set-option global diffview_face_modified 'white,rgb:7a5c3a'
#   set-option global diffview_face_removed  'white,rgb:7a3a3a+s'

declare-option -hidden range-specs diffview_added_ranges
declare-option -hidden range-specs diffview_removed_ranges
declare-option -hidden str diffview_hunks
declare-option -hidden str diffview_ref

declare-option -docstring "columns subtracted from the window width when wrapping removed/ghost lines (room for the gutter, e.g. number-lines)" \
    int diffview_wrap_margin 4

declare-option -docstring "face for added lines in diff-view" \
    str diffview_face_added "white,rgb:2f6f6f"
declare-option -docstring "face for modified (replaced) lines in diff-view" \
    str diffview_face_modified "white,rgb:7a5c3a"
declare-option -docstring "face for removed/ghost lines in diff-view" \
    str diffview_face_removed "white,rgb:7a3a3a+s"

define-command diff-view -params 0..1 -docstring "diff-view [<ref>]: show inline diff for the current buffer against <ref> (default HEAD)" %{
    diff-view-refresh %arg{1}
    set-option window diffview_ref %arg{1}
    try %{ add-highlighter window/diffview-added ranges diffview_added_ranges }
    try %{ add-highlighter window/diffview-removed replace-ranges diffview_removed_ranges }
    # Ghost lines are pre-wrapped to the window width, so re-wrap on resize.
    remove-hooks window diffview
    hook -group diffview window WinResize .* %{ diff-view-refresh %opt{diffview_ref} }
}

define-command diff-view-close -docstring "Hide the inline diff view" %{
    try %{ remove-highlighter window/diffview-added }
    try %{ remove-highlighter window/diffview-removed }
    remove-hooks window diffview
    set-option buffer diffview_hunks ""
}

define-command diff-view-next-hunk -docstring "diff-view-next-hunk: jump to the next diff block computed by diff-view, wrapping around the buffer" %{
    diff-view-goto-hunk next
}

define-command diff-view-prev-hunk -docstring "diff-view-prev-hunk: jump to the previous diff block computed by diff-view, wrapping around the buffer" %{
    diff-view-goto-hunk prev
}

define-command -hidden -params 1 diff-view-goto-hunk %{
    evaluate-commands %sh{
        direction=$1
        hunks="$kak_opt_diffview_hunks"
        if [ -z "$hunks" ]; then
            printf 'fail %%{diff-view: no diff hunks, run diff-view first}\n'
            exit
        fi

        cur=$kak_cursor_line
        prev_hunk=""
        next_hunk=""
        for hunk in $hunks; do
            if   [ "$hunk" -lt "$cur" ]; then
                prev_hunk=$hunk
            elif [ "$hunk" -gt "$cur" ]; then
                next_hunk=$hunk
                break
            fi
        done

        wrapped=false
        if [ "$direction" = next ]; then
            if [ -z "$next_hunk" ]; then
                next_hunk=${hunks%% *}
                wrapped=true
            fi
            printf 'select %s.1,%s.1\n' "$next_hunk" "$next_hunk"
        else
            if [ -z "$prev_hunk" ]; then
                prev_hunk=${hunks##* }
                wrapped=true
            fi
            printf 'select %s.1,%s.1\n' "$prev_hunk" "$prev_hunk"
        fi

        if [ "$wrapped" = true ]; then
            printf 'echo -markup %%{{Information}diff-view: hunk search wrapped around buffer}\n'
        fi
    }
}

define-command diff-view-file -params 1..2 -docstring "diff-view-file <path> [<ref>]: open <path> and show its inline diff against <ref> (default HEAD)" %{
    edit -existing -- %arg{1}
    diff-view %arg{2}
}

define-command -hidden -params 0..1 diff-view-refresh %{
    evaluate-commands %sh{
        ref=${1:-HEAD}
        dir=$(dirname "$kak_buffile")
        cd "$dir" 2>/dev/null || { printf 'fail %%{diff-view: cannot cd to buffer directory}\n'; exit; }
        if ! toplevel=$(git rev-parse --show-toplevel 2>/dev/null); then
            printf 'fail %%{diff-view: not inside a git repository}\n'
            exit
        fi
        if ! git -C "$toplevel" rev-parse --verify --quiet "${ref}^{commit}" >/dev/null; then
            printf 'fail %%{diff-view: no such ref: %s}\n' "$ref"
            exit
        fi
        relpath=$(git ls-files --full-name -- "$kak_buffile" 2>/dev/null)
        if [ -z "$relpath" ]; then
            printf 'fail %%{diff-view: file is not tracked by git}\n'
            exit
        fi
        git -C "$toplevel" diff --no-color --no-ext-diff -U0 "$ref" -- "$relpath" | perl -e '
            use strict; use warnings; use utf8;
            binmode(STDIN, ":utf8"); binmode(STDOUT, ":utf8");
            my $ts = $ENV{kak_timestamp};
            my (@added, @removed, @hunks);

            # User-configurable faces (see diffview_face_* options).
            my $ADD_FACE = $ENV{kak_opt_diffview_face_added};
            my $MOD_FACE = $ENV{kak_opt_diffview_face_modified};
            my $DEL_FACE = $ENV{kak_opt_diffview_face_removed};

            sub esc { my $s = shift; $s =~ s/\\/\\\\/g; $s =~ s/\x7b/\\\x7b/g; $s =~ s/\|/\\|/g; return $s; }
            # replace-ranges text is not wrapped by the wrap highlighter,
            # so wrap removed lines ourselves. Tabs and wide chars count
            # as one column.
            my $WIDTH = ($ENV{kak_window_width} || 80) - ($ENV{kak_opt_diffview_wrap_margin} || 0);
            sub wrap_line {
                my $s = shift;
                return ($s) if $WIDTH < 10;
                my ($indent) = $s =~ /^(\s*)/;
                my $prefix = "↪ " . $indent;
                $prefix = "↪ " if length($prefix) > $WIDTH / 2;
                my @out;
                my $lead = length($indent);
                while (length($s) > $WIDTH) {
                    # Break at the last space past the indent/marker, else hard break.
                    my $cut = rindex(substr($s, 0, $WIDTH + 1), " ");
                    if ($cut > $lead) {
                        push @out, substr($s, 0, $cut);
                        $s = substr($s, $cut + 1);
                    } else {
                        push @out, substr($s, 0, $WIDTH);
                        $s = substr($s, $WIDTH);
                    }
                    $s = $prefix . $s;
                    $lead = length($prefix);
                }
                push @out, $s;
                return @out;
            }
            sub bytelen { my $s = shift; utf8::encode($s); return length($s); }

            sub kq  { my $s = shift; $s =~ s/'"'"'/'"'"''"'"'/g; return "'"'"'" . $s . "'"'"'"; }

            while (<STDIN>) {
                chomp;
                next unless /^\@\@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? \@\@/;
                my $from_count = defined($1) ? $1 : 1;
                my $to_line    = $2;
                my $to_count   = defined($3) ? $3 : 1;

                # One anchor per hunk, at the same line the removed-ranges
                # ghost text and the first added/modified line sit on, so
                # jumping lands exactly where the highlighting starts.
                push @hunks, $to_line;

                my @rm_lines;
                for (1..$from_count) {
                    my $l = <STDIN>; chomp $l; $l =~ s/^-//;
                    push @rm_lines, $l;
                }
                my @add_lines;
                for (1..$to_count) {
                    my $l = <STDIN>; chomp $l; $l =~ s/^\+//;
                    push @add_lines, $l;
                }

                if (@rm_lines) {
                    # Each \n-separated line of a replace-ranges markup
                    # string is parsed independently, so the face tag
                    # must be repeated on every line, not just the first.
                    push @removed, "$to_line.1+0|"
                        . join("", map { "{$DEL_FACE}" . esc($_) . "\n" }
                                   map { wrap_line($_) } @rm_lines);
                }

                my $paired = $from_count < $to_count ? $from_count : $to_count;
                for my $i (0..$#add_lines) {
                    my $len = bytelen($add_lines[$i]);
                    next unless $len > 0;
                    my $line = $to_line + $i;
                    my $face = $i < $paired ? $MOD_FACE : $ADD_FACE;
                    push @added, "$line.1,$line.$len|$face";
                }
            }

            print "set-option buffer diffview_added_ranges "
                . join(" ", $ts, map { kq($_) } @added) . "\n";
            print "set-option buffer diffview_removed_ranges "
                . join(" ", $ts, map { kq($_) } @removed) . "\n";
            print "set-option buffer diffview_hunks "
                . kq(join(" ", sort { $a <=> $b } @hunks)) . "\n";
        '
    }
}
