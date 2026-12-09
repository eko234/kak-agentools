// cck is a small daemon that bridges kakoune to the `claude` CLI (Claude Code),
// run in headless print mode. It keeps a per-kakoune-session Claude session_id
// so conversations continue across invocations, and shells out to `claude -p`
// for every message instead of talking to the Anthropic API directly.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"sort"
	"strings"
	"sync"
	"time"
)

// claudeTimeout bounds a single `claude -p` invocation. kakoune's own side
// is never blocked on it — cck.kak fires the request backgrounded (`&`) —
// so this exists only as a last-resort ceiling against a truly hung
// process, not for UI responsiveness. It matters when it's hit though: the
// subprocess is SIGKILLed (confirmed: everything not yet flushed to stdout
// is lost, including the final result line that carries the session id, so
// the conversation becomes unresumable and whatever the task was doing is
// simply gone). Real agentic work — many tool calls, a subagent doing
// something substantial — can legitimately run long, so this is generous
// rather than tight.
const claudeTimeout = 60 * time.Minute

// headlessModeNotice is appended to the default system prompt so the model
// knows it's running non-interactively (via `claude -p`, bridged into
// kakoune by cck) and can proactively point the user at cck-tui instead of
// attempting or silently skipping something that needs a real terminal.
const headlessModeNotice = `You are running in headless/print mode (` + "`claude -p`" + `), bridged into the user's kakoune editor by a plugin called cck. There is no interactive terminal here: permission prompts are auto-approved rather than shown.

Interaction with the user is chat-only: there is no popup, menu, or other widget available, and there never will be — don't look for one or assume one might exist. If you need the user to pick between options, confirm something, or answer any question, just ask in your normal chat reply and wait for their next message, exactly like a normal conversation. Plans, diffs, and any other long or structured content also just goes in your normal chat reply — the chat buffer already renders markdown.

Anything that needs real-time interactive input beyond plain chat — a browser-based OAuth/authentication flow for an MCP connector, entering an interactive TUI-only mode, or similar — genuinely will not work here. If the user's request needs one of those, say so plainly and suggest they run ` + "`cck-tui`" + ` in kakoune, which reopens this same conversation (by session id) in Claude Code's normal interactive TUI, where those features work as expected. Don't suggest it for things that work fine headlessly — only when you've hit something that actually requires interactivity.`

// streamLine is the shape of the subset of `claude --output-format
// stream-json` line types we care about: incremental text deltas, the
// complete tool_use/tool_result blocks that show up on full assistant/user
// message frames (not the incremental stream_event deltas — tool inputs
// only arrive fully formed on the complete frame), and the final result
// line that carries the session id to resume next time.
type streamLine struct {
	Type string `json:"type"`

	// present on type=="stream_event"
	Event struct {
		Type  string `json:"type"`
		Delta struct {
			Type string `json:"type"`
			Text string `json:"text"`
		} `json:"delta"`
	} `json:"event"`

	// present on type=="assistant" (tool_use blocks) and type=="user"
	// (tool_result blocks) — the complete message, not a delta.
	Message struct {
		Content []contentBlock `json:"content"`
	} `json:"message"`

	// present on type=="result"
	Result    string `json:"result"`
	SessionID string `json:"session_id"`
	IsError   bool   `json:"is_error"`
}

// contentBlock covers both a tool_use block (Type/ID/Name/Input) and a
// tool_result block (Type/ToolUseID/IsError/Content) — whichever fields
// don't apply to a given block's Type are just left zero.
type contentBlock struct {
	Type string `json:"type"`

	// tool_use
	ID    string          `json:"id"`
	Name  string          `json:"name"`
	Input json.RawMessage `json:"input"`

	// tool_result
	ToolUseID string          `json:"tool_use_id"`
	IsError   bool            `json:"is_error"`
	Content   json.RawMessage `json:"content"`
}

// toolResultText renders a tool_result block's content field for display.
// It's usually a plain JSON string; fall back to the raw JSON for the rarer
// shapes (e.g. a content-block array) rather than failing to show anything.
func toolResultText(raw json.RawMessage) string {
	var s string
	if err := json.Unmarshal(raw, &s); err == nil {
		return s
	}
	return string(raw)
}

// sessionInfo is what we remember about a kakoune session's Claude Code
// conversation: enough to resume it, and enough to recognize it at a glance
// in a picker (cck-sessions / cck-attach).
type sessionInfo struct {
	ClaudeID   string
	Pwd        string
	LastPrompt string
	UpdatedAt  time.Time

	// Busy serializes messages within a single kakoune session: two `claude
	// -p --resume <id>` invocations racing on the same session id silently
	// drop one turn from the persisted transcript rather than erroring
	// (confirmed empirically — see the concurrency-race writeup). A second
	// message arriving while one is still in flight waits here instead of
	// racing, so a follow-up sent before a long task finishes queues
	// cleanly rather than corrupting history.
	Busy sync.Mutex
}

var (
	sessMu   sync.Mutex
	sessions = map[string]*sessionInfo{} // kakoune session name -> info
)

// sanitizeForTSV strips characters that would break the "cmd:list" TSV wire
// format or a single-line report row.
func sanitizeForTSV(s string) string {
	s = strings.ReplaceAll(s, "\t", " ")
	s = strings.ReplaceAll(s, "\n", " ")
	return strings.TrimSpace(s)
}

func truncate(s string, n int) string {
	s = sanitizeForTSV(s)
	r := []rune(s)
	if len(r) > n {
		return string(r[:n]) + "…"
	}
	return s
}

// writeSessionList answers a "cmd:list" query directly on the connection,
// as plain TSV: session<TAB>pwd<TAB>age<TAB>last prompt. It's meant to be
// piped straight into fzf from kakoune, so it never touches a chat fifo.
func writeSessionList(conn net.Conn) {
	sessMu.Lock()
	type row struct {
		ses string
		*sessionInfo
	}
	rows := make([]row, 0, len(sessions))
	for ses, info := range sessions {
		rows = append(rows, row{ses, info})
	}
	sessMu.Unlock()

	sort.Slice(rows, func(i, j int) bool { return rows[i].UpdatedAt.After(rows[j].UpdatedAt) })

	for _, r := range rows {
		fmt.Fprintf(conn, "%s\t%s\t%s ago\t%s\n",
			r.ses, r.Pwd, time.Since(r.UpdatedAt).Round(time.Second), r.LastPrompt)
	}
}

// writeResumeInfo answers a "cmd:resume;ses:<name>" query with
// "<pwd>\t<claude-session-id>\n", for cck-tui to drop into `claude --resume
// <id>` in a popup. Both fields come back empty if this kakoune session has
// no Claude Code conversation yet.
func writeResumeInfo(conn net.Conn, rest string) {
	ses, _ := strings.CutPrefix(strings.TrimSpace(rest), "ses:")

	sessMu.Lock()
	info := sessions[ses]
	sessMu.Unlock()

	if info == nil {
		fmt.Fprint(conn, "\t\n")
		return
	}
	fmt.Fprintf(conn, "%s\t%s\n", info.Pwd, info.ClaudeID)
}

// writeSessionReport writes a human-readable listing into a chat fifo, for
// "@sessions" (a quick eyeball from inside the buffer, no fzf needed).
func writeSessionReport(outputFile *os.File) {
	sessMu.Lock()
	type row struct {
		ses string
		*sessionInfo
	}
	rows := make([]row, 0, len(sessions))
	for ses, info := range sessions {
		rows = append(rows, row{ses, info})
	}
	sessMu.Unlock()

	sort.Slice(rows, func(i, j int) bool { return rows[i].UpdatedAt.After(rows[j].UpdatedAt) })

	if len(rows) == 0 {
		outputFile.WriteString("No known Claude Code sessions.\n")
		outputFile.Sync()
		return
	}

	var b strings.Builder
	b.WriteString("Known Claude Code sessions:\n")
	for _, r := range rows {
		fmt.Fprintf(&b, "  %-16s  %s  (%s ago)  %q\n",
			r.ses, r.Pwd, time.Since(r.UpdatedAt).Round(time.Second), r.LastPrompt)
	}
	outputFile.WriteString(b.String())
	outputFile.Sync()
}

// attachSession hands current kakoune session `ses` off to the Claude Code
// conversation currently owned by kakoune session `target`. This is a
// handoff, not a fork: target's mapping is deleted so at most one kakoune
// session is ever resuming a given Claude session id, avoiding concurrent
// `claude --resume` writers on the same transcript.
func attachSession(outputFile *os.File, ses, target string) {
	if target == "" {
		outputFile.WriteString("usage: @attach <session-name> (see cck-sessions for a list)\n")
		outputFile.Sync()
		return
	}
	if target == ses {
		outputFile.WriteString("that's already this session.\n")
		outputFile.Sync()
		return
	}

	sessMu.Lock()
	info, ok := sessions[target]
	if ok {
		sessions[ses] = info
		delete(sessions, target)
	}
	sessMu.Unlock()

	if !ok {
		outputFile.WriteString(fmt.Sprintf("no known session named %q (see cck-sessions).\n", target))
		outputFile.Sync()
		return
	}

	outputFile.WriteString(fmt.Sprintf("Attached: now continuing %q's conversation (last active in %s).\n", target, info.Pwd))
	outputFile.Sync()
}

func handleConnection(conn net.Conn) {
	defer conn.Close()

	data, err := io.ReadAll(conn)
	if err != nil {
		log.Printf("error reading connection: %v", err)
		return
	}
	msg := string(data)

	if strings.HasPrefix(msg, "cmd:list") {
		writeSessionList(conn)
		return
	}

	if strings.HasPrefix(msg, "cmd:resume;") {
		writeResumeInfo(conn, strings.TrimPrefix(msg, "cmd:resume;"))
		return
	}

	parts := strings.SplitN(msg, ";", 4)
	if len(parts) != 4 {
		log.Printf("can't decode message: %q", msg)
		return
	}

	out, _ := strings.CutPrefix(parts[0], "out:")
	ses, _ := strings.CutPrefix(parts[1], "ses:")
	// pwd travels in-band rather than a synchronous callback into the
	// sending kakoune session: that session is blocked on the nc call until
	// we respond, so querying it back here would deadlock.
	pwd, _ := strings.CutPrefix(parts[2], "pwd:")
	in, _ := strings.CutPrefix(parts[3], "in:")
	in = strings.TrimRight(in, "\n")

	outputFile, err := os.OpenFile(out, os.O_RDWR, os.ModeNamedPipe)
	if err != nil {
		log.Printf("failed to open output fifo %q: %v", out, err)
		return
	}
	defer outputFile.Close()

	trimmedIn := strings.TrimSpace(in)
	switch {
	case trimmedIn == "@clear":
		sessMu.Lock()
		delete(sessions, ses)
		sessMu.Unlock()
		outputFile.WriteString("Session cleared, next message starts a fresh Claude Code conversation.\n")
		outputFile.Sync()
		return
	case trimmedIn == "@sessions":
		writeSessionReport(outputFile)
		return
	case trimmedIn == "@attach" || strings.HasPrefix(trimmedIn, "@attach "):
		target := strings.TrimSpace(strings.TrimPrefix(trimmedIn, "@attach"))
		attachSession(outputFile, ses, target)
		return
	}

	pwd = strings.TrimSpace(pwd)

	sessMu.Lock()
	info := sessions[ses]
	if info == nil {
		info = &sessionInfo{}
		sessions[ses] = info
	}
	sessMu.Unlock()

	// A second message for this kakoune session arriving while one is still
	// in flight must wait its turn rather than run concurrently: two `claude
	// -p --resume <id>` invocations racing on the same id silently drop one
	// turn from the persisted transcript instead of erroring (confirmed
	// empirically). Told to the user rather than just going quiet, since a
	// long-running first turn could mean a real wait here.
	if !info.Busy.TryLock() {
		outputFile.WriteString("(waiting for the previous message to finish first...)\n")
		outputFile.Sync()
		info.Busy.Lock()
	}
	defer info.Busy.Unlock()

	sessMu.Lock()
	resumeID := info.ClaudeID
	sessMu.Unlock()

	args := []string{
		"-p", in,
		"--output-format", "stream-json",
		"--include-partial-messages",
		"--verbose",
		// "--permission-mode", "dontAsk",
		"--dangerously-skip-permissions",
		"--append-system-prompt", headlessModeNotice,
	}
	if resumeID != "" {
		args = append(args, "--resume", resumeID)
	}

	ctx, cancel := context.WithTimeout(context.Background(), claudeTimeout)
	defer cancel()

	cmd := exec.CommandContext(ctx, "claude", args...)
	cmd.Dir = pwd

	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		outputFile.WriteString(fmt.Sprintf("claude invocation failed: %s\n", err.Error()))
		outputFile.Sync()
		return
	}
	var stderr strings.Builder
	cmd.Stderr = &stderr

	if err := cmd.Start(); err != nil {
		outputFile.WriteString(fmt.Sprintf("claude invocation failed: %s\n", err.Error()))
		outputFile.Sync()
		return
	}

	var sessionID string
	var wroteAny bool
	// tool_use id -> tool name, from the assistant frame that announced the
	// call, so the matching user/tool_result frame (which only carries the
	// id) can report which tool it was for. Also doubles as "already
	// announced"/"already reported" guards, since these complete frames can
	// repeat a block across lines as the rest of the message fills in.
	pendingTools := map[string]string{}
	scanner := bufio.NewScanner(stdoutPipe)
	scanner.Buffer(make([]byte, 0, 64*1024), 16*1024*1024)
	for scanner.Scan() {
		var line streamLine
		if err := json.Unmarshal(scanner.Bytes(), &line); err != nil {
			continue
		}

		switch line.Type {
		case "stream_event":
			if line.Event.Type == "content_block_delta" && line.Event.Delta.Type == "text_delta" && line.Event.Delta.Text != "" {
				outputFile.WriteString(line.Event.Delta.Text)
				outputFile.Sync()
				wroteAny = true
			}
		case "assistant":
			for _, block := range line.Message.Content {
				if block.Type != "tool_use" {
					continue
				}
				if _, already := pendingTools[block.ID]; already {
					continue
				}
				pendingTools[block.ID] = block.Name
				if wroteAny {
					outputFile.WriteString("\n")
				}
				fmt.Fprintf(outputFile, "→ %s(%s)\n", block.Name, truncate(string(block.Input), 150))
				outputFile.Sync()
				wroteAny = true
			}
		case "user":
			for _, block := range line.Message.Content {
				if block.Type != "tool_result" {
					continue
				}
				name, ok := pendingTools[block.ToolUseID]
				if !ok {
					continue
				}
				delete(pendingTools, block.ToolUseID)
				mark := "✓"
				if block.IsError {
					mark = "✗"
				}
				if wroteAny {
					outputFile.WriteString("\n")
				}
				fmt.Fprintf(outputFile, "%s %s → %s\n", mark, name, truncate(toolResultText(block.Content), 150))
				outputFile.Sync()
				wroteAny = true
			}
		case "result":
			sessionID = line.SessionID
			if line.IsError {
				if wroteAny {
					outputFile.WriteString("\n")
				}
				outputFile.WriteString(fmt.Sprintf("claude reported an error: %s\n", line.Result))
				outputFile.Sync()
			}
		}
	}

	if err := cmd.Wait(); err != nil {
		msg := err.Error()
		if s := stderr.String(); s != "" {
			msg = fmt.Sprintf("%s: %s", msg, s)
		}
		if wroteAny {
			outputFile.WriteString("\n")
		}
		outputFile.WriteString(fmt.Sprintf("claude invocation failed: %s\n", msg))
		outputFile.Sync()
		return
	}

	if wroteAny {
		outputFile.WriteString("\n")
		outputFile.Sync()
	}

	if sessionID != "" {
		sessMu.Lock()
		// info is the same pointer stored above; mutate in place so the
		// buffer/cursor/selection fields set earlier this turn survive.
		info := sessions[ses]
		if info == nil {
			info = &sessionInfo{}
			sessions[ses] = info
		}
		info.ClaudeID = sessionID
		info.Pwd = pwd
		info.LastPrompt = truncate(in, 80)
		info.UpdatedAt = time.Now()
		sessMu.Unlock()
	}
}

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "6970"
	}

	listener, err := net.Listen("tcp", ":"+port)
	if err != nil {
		log.Fatalf("listen error: %v", err)
	}
	defer listener.Close()

	log.Printf("cck daemon listening on :%s (talking to `claude` in %s mode)", port, "print")

	for {
		conn, err := listener.Accept()
		if err != nil {
			log.Printf("accept error: %v", err)
			continue
		}
		go handleConnection(conn)
	}
}
