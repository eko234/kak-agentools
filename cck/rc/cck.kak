declare-option str ccktempprefix /tmp/ccckak

declare-option str cckchatoutfifo
declare-option str cckchatinhost localhost
declare-option str cckchatinport 6970
declare-option str ccksel
declare-option str ccktuipwd
declare-option str ccktuiid

declare-option bool cckstarted false

define-command opencck -hidden -override %{
  eval -try-client tools %{
    edit -fifo %opt{cckchatoutfifo} chatcck
    # Deliberately not filetype=markdown: that's commonly hooked (e.g. to
    # enable LSP/semantic tokens) for real markdown files, and this
    # buffer updates very rapidly while streaming -- re-triggering that
    # kind of analysis on every delta chugs memory for no benefit on a
    # chat transcript. Get markdown's highlighting without its filetype.
    set buffer filetype cck-chat
    require-module markdown
    try %{ add-highlighter window/cck-chat-markdown ref markdown }
  }
}

define-command cck -override -params 0.. -docstring "cck <message>: ask Claude Code, optionally with the current selection attached" %{
  evaluate-commands %sh{
    if [ "$kak_opt_cckstarted" = false ]; then
      outfifo=$(mktemp -u "${kak_opt_ccktempprefix}XXXXXXXX")
      mkfifo "$outfifo"
      echo "set-option global cckchatoutfifo '$outfifo'"
      echo "set-option global cckstarted true"
    fi
  }

  eval %sh{
    sel=$(printf "%s" "$kak_selection" | sed ':a;N;$!ba;s/\n/\\n/g')
    echo "set-option global ccksel %🌙$sel🌙"
  }

  opencck

  nop %sh{
    msg="$*"
    if [ ${#kak_opt_ccksel} -gt 1 ]; then
      msg="$msg $kak_opt_ccksel"
    fi
    # Backgrounded: the daemon resolves pwd itself from what we send, but
    # don't block this client on nc regardless — a slow/hung daemon
    # shouldn't freeze the editor.
    # nc itself returns almost instantly (doesn't hang) when nothing is
    # listening — the illusion of a hang came from swallowing that failure
    # silently instead of reporting it into the chat buffer.
    (
      ncerr=$(printf 'out:%s;ses:%s;pwd:%s;in:%s\n' "$kak_opt_cckchatoutfifo" "$kak_session" "$PWD" "$msg" | nc -N "$kak_opt_cckchatinhost" "$kak_opt_cckchatinport" 2>&1 >/dev/null)
      if [ $? -ne 0 ]; then
        detail=""
        [ -n "$ncerr" ] && detail=" ($ncerr)"
        printf 'cck: could not reach the cck daemon at %s:%s%s — is it running? (see README: make run)\n' "$kak_opt_cckchatinhost" "$kak_opt_cckchatinport" "$detail" > "$kak_opt_cckchatoutfifo"
      fi
    ) >/dev/null 2>&1 &
  }
}

define-command cck-clear -override -docstring "cck-clear: forget this kakoune session's Claude Code conversation" %{
  cck @clear
}

define-command -hidden cck-send-control -override -params 1 %{
  evaluate-commands %sh{
    if [ "$kak_opt_cckstarted" = false ]; then
      outfifo=$(mktemp -u "${kak_opt_ccktempprefix}XXXXXXXX")
      mkfifo "$outfifo"
      echo "set-option global cckchatoutfifo '$outfifo'"
      echo "set-option global cckstarted true"
    fi
  }

  opencck

  nop %sh{
    (
      ncerr=$(printf 'out:%s;ses:%s;pwd:%s;in:%s\n' "$kak_opt_cckchatoutfifo" "$kak_session" "$PWD" "$1" | nc -N "$kak_opt_cckchatinhost" "$kak_opt_cckchatinport" 2>&1 >/dev/null)
      if [ $? -ne 0 ]; then
        detail=""
        [ -n "$ncerr" ] && detail=" ($ncerr)"
        printf 'cck: could not reach the cck daemon at %s:%s%s — is it running? (see README: make run)\n' "$kak_opt_cckchatinhost" "$kak_opt_cckchatinport" "$detail" > "$kak_opt_cckchatoutfifo"
      fi
    ) >/dev/null 2>&1 &
  }
}

define-command cck-sessions -override -docstring "cck-sessions: list known Claude Code sessions in the chat buffer" %{
  cck-send-control "@sessions"
}

define-command -hidden cck-attach-do -override -params 1 %{
  cck-send-control "@attach %arg{1}"
}

define-command cck-attach -override -docstring "cck-attach: fuzzy-pick another kakoune session's Claude Code conversation to take over" %{
  popup --title cck-sessions --kak-script %{ cck-attach-do %opt{popup_output} } -- "printf ""cmd:list\n"" | nc -N %opt{cckchatinhost} %opt{cckchatinport} | fzf --delimiter=""\t"" --with-nth=2,3,4 --preview-window=hidden | cut -f1"
}

define-command cck-tui -override -docstring "cck-tui: escalate this kakoune session's Claude Code conversation into Claude's interactive TUI, in a popup" %{
  evaluate-commands %sh{
    resp=$(printf 'cmd:resume;ses:%s\n' "$kak_session" | nc -N "$kak_opt_cckchatinhost" "$kak_opt_cckchatinport")
    id=$(printf '%s' "$resp" | cut -f2)
    if [ -z "$id" ]; then
      printf '%s\n' "fail 'no Claude Code conversation yet for this kakoune session — talk to cck first'"
      exit 0
    fi
    pwd_field=$(printf '%s' "$resp" | cut -f1)
    echo "set-option global ccktuipwd '$pwd_field'"
    echo "set-option global ccktuiid '$id'"
  }
  popup --title claude-tui -- "cd ""%opt{ccktuipwd}""; claude --resume ""%opt{ccktuiid}"""
}
