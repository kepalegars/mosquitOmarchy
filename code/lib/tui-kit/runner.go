package tuikit

import (
	"bufio"
	"context"
	"errors"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/charmbracelet/bubbles/spinner"
	"github.com/charmbracelet/bubbles/viewport"
	tea "github.com/charmbracelet/bubbletea"
)

type Runner struct {
	Label    string
	spinner  spinner.Model
	viewport viewport.Model
	lines    chan string
	result   chan error
	output   []string
	done     bool
	err      error
	cancel   context.CancelFunc
	progress int
	hasProg  bool
}

const runnerProgressPrefix = "\x01progress "

func (r Runner) Progress() (int, bool) { return r.progress, r.hasProg }

func parseRunnerProgress(line string) (int, bool) {
	if !strings.HasPrefix(line, runnerProgressPrefix) {
		return 0, false
	}
	n, err := strconv.Atoi(strings.TrimSpace(strings.TrimPrefix(line, runnerProgressPrefix)))
	if err != nil {
		return 0, false
	}
	if n > 100 {
		n = 100
	}
	return n, true
}

type RunnerLineMsg struct{ Text string }
type RunnerDoneMsg struct{ Err error }

func NewRunner() Runner {
	sp := spinner.New()
	sp.Spinner = spinner.Dot
	sp.Style = StyleAccent
	return Runner{spinner: sp, viewport: viewport.New(0, 0)}
}

func (r Runner) SetSize(w, h int) Runner {
	r.viewport.Width = w
	r.viewport.Height = h
	return r
}

// line, with stdin left at its default (/dev/null for a nil Cmd.Stdin) —
func (r Runner) Start(label, name string, args ...string) (Runner, tea.Cmd) {
	return r.start(label, name, args...)
}

func (r Runner) start(label, name string, args ...string) (Runner, tea.Cmd) {
	ctx, cancel := context.WithCancel(context.Background())
	r.Label = label
	r.cancel = cancel
	r.lines = make(chan string, 256)
	r.result = make(chan error, 1)
	r.output = nil
	r.done = false
	r.err = nil
	r.progress = 0
	r.hasProg = false
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		if cmd.Process == nil {
			return nil
		}
		return syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
	}
	cmd.WaitDelay = 5 * time.Second
	go runExternal(cmd, r.lines, r.result)
	return r, tea.Batch(r.spinner.Tick, waitForRunnerActivity(r.lines, r.result))
}

func (r Runner) Cancel() {
	if r.cancel != nil {
		r.cancel()
	}
}

func (r Runner) Done() bool     { return r.done }
func (r Runner) Err() error     { return r.err }
func (r Runner) Output() string { return strings.Join(r.output, "\n") }

func waitForRunnerActivity(lines <-chan string, result <-chan error) tea.Cmd {
	return func() tea.Msg {
		line, ok := <-lines
		if ok {
			return RunnerLineMsg{Text: line}
		}
		return RunnerDoneMsg{Err: <-result}
	}
}

func runExternal(cmd *exec.Cmd, lines chan<- string, result chan<- error) {
	defer close(lines)
	pr, pw := io.Pipe()
	cmd.Stdout = pw
	cmd.Stderr = pw
	scanDone := make(chan struct{})
	go func() {
		defer close(scanDone)
		scanner := bufio.NewScanner(pr)
		scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)
		for scanner.Scan() {
			lines <- scanner.Text()
		}
	}()
	if err := cmd.Start(); err != nil {
		pw.Close()
		<-scanDone
		result <- err
		return
	}
	err := cmd.Wait()
	pw.Close()
	pr.Close()
	<-scanDone
	result <- waitErr(err, cmd.ProcessState)
}

func waitErr(err error, ps *os.ProcessState) error {
	if errors.Is(err, exec.ErrWaitDelay) && ps != nil && ps.ExitCode() == 0 {
		return nil
	}
	return err
}

func (r Runner) Update(msg tea.Msg) (Runner, tea.Cmd) {
	switch m := msg.(type) {
	case RunnerLineMsg:
		if pct, ok := parseRunnerProgress(m.Text); ok {
			if pct < 0 {
				r.hasProg = false
				r.progress = 0
			} else {
				r.progress, r.hasProg = pct, true
			}
			return r, waitForRunnerActivity(r.lines, r.result)
		}
		r.output = append(r.output, m.Text)
		atBottom := r.viewport.Height <= 0 || r.viewport.AtBottom()
		r.viewport.SetContent(strings.Join(r.output, "\n"))
		if atBottom {
			r.viewport.GotoBottom()
		}
		return r, waitForRunnerActivity(r.lines, r.result)
	case RunnerDoneMsg:
		r.done = true
		r.err = m.Err
		return r, nil
	case spinner.TickMsg:
		if r.done {
			return r, nil
		}
		var cmd tea.Cmd
		r.spinner, cmd = r.spinner.Update(m)
		return r, cmd
	}
	if km, ok := msg.(tea.KeyMsg); ok {
		switch km.String() {
		case "home", "g":
			r.viewport.GotoTop()
			return r, nil
		case "end", "G":
			r.viewport.GotoBottom()
			return r, nil
		}
	}
	var cmd tea.Cmd
	r.viewport, cmd = r.viewport.Update(msg)
	return r, cmd
}

func (r Runner) View() string {
	r.spinner.Style = StyleAccent
	status := r.spinner.View() + " " + r.Label + "…"
	if r.done {
		if r.err != nil {
			status = StyleErr.Render("✗ "+r.Label+" failed: ") + r.err.Error()
		} else {
			status = StyleOK.Render("✓ " + r.Label + " done")
		}
	}
	body := status + "\n\n" + r.viewport.View()
	return StyleFrame.Render(body)
}

func (r Runner) ShortcutsHint() string {
	scrollable := r.viewport.Height > 0 && r.viewport.TotalLineCount() > r.viewport.Height
	if r.done {
		if scrollable {
			return StyleHelp.Render(ScrollHint + " · enter/l · esc/h/q continue")
		}
		return StyleHelp.Render("enter/l · esc/h/q continue")
	}
	if scrollable {
		return StyleHelp.Render(ScrollHint + " · esc/h/q cancel")
	}
	return StyleHelp.Render("esc/h/q cancel")
}
