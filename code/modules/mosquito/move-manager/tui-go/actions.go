package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
)

func actionsBin() string {
	exe, err := os.Executable()
	if err == nil {
		cand := filepath.Join(filepath.Dir(exe), "mosquito-move-manager-actions")
		if _, statErr := os.Stat(cand); statErr == nil {
			return cand
		}
	}
	return "mosquito-move-manager-actions" // fall back to PATH
}

func runnerReportedDownload(output string) bool {
	sc := bufio.NewScanner(bytes.NewReader([]byte(output)))
	last := ""
	for sc.Scan() {
		if l := strings.TrimSpace(sc.Text()); l != "" {
			last = l
		}
	}
	return last == "DOWNLOADED=true"
}

func runQuick(args ...string) ([]byte, error) {
	cmd := exec.Command(actionsBin(), args...)
	var out, errb bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &errb
	if err := cmd.Run(); err != nil {
		if errb.Len() > 0 {
			return nil, errAction{msg: errb.String()}
		}
		return nil, err
	}
	return out.Bytes(), nil
}

type errAction struct{ msg string }

func (e errAction) Error() string { return e.msg }

type BundleItem struct {
	Path  string `json:"path"`
	Label string `json:"label"`
}

type ExeItem struct {
	Path  string `json:"path"`
	Label string `json:"label"`
}

type MoveStatus struct {
	Connected          bool   `json:"connected"`
	Host               string `json:"host"`
	Address            string `json:"address"`
	HideConverted      bool   `json:"hide_converted"`
	MoveDir            string `json:"move_dir"`
	AbletonVer         string `json:"ableton_version"`
	FilePicker         string `json:"file_picker"`
	SuperfileInstalled bool   `json:"superfile_installed"`
	OpenAlsYdotool     bool   `json:"open_als_ydotool"`
}

type statusMsg struct {
	status MoveStatus
	err    error
	skip   bool
}

type bundlesMsg struct {
	items []BundleItem
	err   error
}

type abletonConflictMsg struct {
	running bool
	err     error
}

func checkAbletonConflictCmd() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("check-ableton-conflict")
		if err != nil {
			return abletonConflictMsg{err: err}
		}
		var v struct {
			Running bool `json:"running"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return abletonConflictMsg{err: fmt.Errorf("check-ableton-conflict: %w", err)}
		}
		return abletonConflictMsg{running: v.Running}
	}
}

func extractAlsPath(output string) (string, bool) {
	sc := bufio.NewScanner(strings.NewReader(output))
	for sc.Scan() {
		if l := strings.TrimSpace(sc.Text()); strings.HasPrefix(l, "ALS_PATH=") {
			return strings.TrimPrefix(l, "ALS_PATH="), true
		}
	}
	return "", false
}

func extractBitwigPID(output string) int {
	sc := bufio.NewScanner(strings.NewReader(output))
	for sc.Scan() {
		l := strings.TrimSpace(sc.Text())
		if strings.HasPrefix(l, "BITWIG_PID=") {
			if n, err := strconv.Atoi(strings.TrimSpace(strings.TrimPrefix(l, "BITWIG_PID="))); err == nil {
				return n
			}
		}
	}
	return 0
}

func runnerExitCode(err error) int {
	var ee *exec.ExitError
	if errors.As(err, &ee) {
		return ee.ExitCode()
	}
	return -1
}

func presetOutputPaths(output string) []string {
	var paths []string
	sc := bufio.NewScanner(strings.NewReader(output))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if i := strings.Index(line, "->"); i >= 0 {
			if p := strings.TrimSpace(line[i+2:]); p != "" {
				paths = append(paths, p)
			}
		}
	}
	return paths
}

type exesMsg struct {
	items []ExeItem
	err   error
}

type pathMsg struct {
	kind string
	path string
	err  error
}
type actionOKMsg struct{ what string }
type actionErrMsg struct{ err error }

type silentDoneMsg struct{ err error }

func runSilent(args ...string) tea.Cmd {
	return func() tea.Msg {
		_, err := runQuick(args...)
		return silentDoneMsg{err: err}
	}
}

type managerPollResultMsg struct {
	running bool
	newest  string
	err     error
}

func managerPollCmd() tea.Cmd {
	return tea.Tick(time.Second, func(time.Time) tea.Msg {
		out, err := runQuick("manager-poll")
		if err != nil {
			return managerPollResultMsg{err: err}
		}
		var v struct {
			Running bool   `json:"running"`
			Newest  string `json:"newest"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return managerPollResultMsg{err: fmt.Errorf("manager-poll: %w", err)}
		}
		return managerPollResultMsg{running: v.Running, newest: v.Newest}
	})
}

func finishManagerAndList() tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("finish-manager-session"); err != nil {
			return managerPollResultMsg{err: err}
		}
		out, err := runQuick("list-bundles")
		if err != nil {
			return bundlesMsg{err: err}
		}
		items, err := decodeJSONLines[BundleItem](out)
		return bundlesMsg{items: items, err: err}
	}
}

func fetchPath(kind string, args ...string) tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick(args...)
		if err != nil {
			return pathMsg{kind: kind, err: err}
		}
		if len(bytes.TrimSpace(out)) == 0 {
			return pathMsg{kind: kind, err: fmt.Errorf("%s: no output", args[0])}
		}
		var v struct {
			Path string `json:"path"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return pathMsg{kind: kind, err: fmt.Errorf("%s: %w", args[0], err)}
		}
		return pathMsg{kind: kind, path: v.Path}
	}
}

func pickBundleFileViaSuperfileEmbedded() tea.Cmd {
	return pickViaSuperfileEmbedded("pick-file", "")
}

func pickViaSuperfileEmbedded(kind string, dir string) tea.Cmd {
	tmp, err := os.CreateTemp("", "move-manager-pick-*")
	if err != nil {
		return func() tea.Msg { return pathMsg{kind: kind, err: err} }
	}
	tmpPath := tmp.Name()
	tmp.Close()
	os.Remove(tmpPath) // spf writes this path itself on pick; must not pre-exist as a stale non-empty file
	if dir == "" {
		dir, _ = os.UserHomeDir()
	}
	cmd := exec.Command("spf", "--chooser-file", tmpPath, dir)
	return tea.ExecProcess(cmd, func(err error) tea.Msg {
		defer os.Remove(tmpPath)
		if err != nil {
			return pathMsg{kind: kind, err: err}
		}
		data, rerr := os.ReadFile(tmpPath)
		if rerr != nil || len(bytes.TrimSpace(data)) == 0 {
			return pathMsg{kind: kind} // quit/Esc without picking -- a cancel, not an error
		}
		return pathMsg{kind: kind, path: strings.TrimSpace(string(data))}
	})
}

func fetchStatus() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("status-json")
		if err != nil {
			return statusMsg{err: err}
		}
		if len(bytes.TrimSpace(out)) == 0 {
			return statusMsg{skip: true}
		}
		var s MoveStatus
		if err := json.Unmarshal(out, &s); err != nil {
			return statusMsg{err: fmt.Errorf("status-json: %w", err)}
		}
		return statusMsg{status: s}
	}
}

func setFilePickerAndRefetch(mode string) tea.Cmd {
	return func() tea.Msg {
		_, _ = runQuick("set-file-picker", mode)
		out, err := runQuick("status-json")
		if err != nil {
			return statusMsg{err: err}
		}
		if len(bytes.TrimSpace(out)) == 0 {
			return statusMsg{skip: true}
		}
		var s MoveStatus
		if err := json.Unmarshal(out, &s); err != nil {
			return statusMsg{err: fmt.Errorf("status-json: %w", err)}
		}
		return statusMsg{status: s}
	}
}

func fetchBundles() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-bundles")
		if err != nil {
			return bundlesMsg{err: err}
		}
		items, err := decodeJSONLines[BundleItem](out)
		return bundlesMsg{items: items, err: err}
	}
}

func fetchAbletonExes() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("list-ableton-exes")
		if err != nil {
			return exesMsg{err: err}
		}
		items, err := decodeJSONLines[ExeItem](out)
		return exesMsg{items: items, err: err}
	}
}

func decodeJSONLines[T any](out []byte) ([]T, error) {
	var items []T
	sc := bufio.NewScanner(bytes.NewReader(out))
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	for sc.Scan() {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}
		var t T
		if err := json.Unmarshal(line, &t); err != nil {
			return nil, err
		}
		items = append(items, t)
	}
	return items, sc.Err()
}

func runFireAndForget(what string, args ...string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick(args...); err != nil {
			return actionErrMsg{err: err}
		}
		return actionOKMsg{what: what}
	}
}

type toastOKMsg struct{ what string }

func fireToast(what string, action string) tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick(action); err != nil {
			return actionErrMsg{err: err}
		}
		return toastOKMsg{what: what}
	}
}

func openSchwungManagerCmd() tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("open-schwung-manager"); err != nil {
			return actionErrMsg{err: err}
		}
		return toastOKMsg{what: "Schwung Manager opened"}
	}
}

func openMoveManagerCmd() tea.Cmd {
	return func() tea.Msg {
		if _, err := runQuick("open-manager"); err != nil {
			return actionErrMsg{err: err}
		}
		return toastOKMsg{what: "Move Manager opened"}
	}
}

type presetStatusMsg struct {
	presetsDir   string
	searchRoot   string
	defaultDir   string // .adg picker start (Ableton preset folder)
	bwDefaultDir string // .bwpreset picker start (manager working dir)
	connected    bool
	err          error
}

func fetchPresetStatus() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("preset-status-json")
		if err != nil {
			return presetStatusMsg{err: err}
		}
		var v struct {
			PresetsDir   string `json:"presets_dir"`
			SearchRoot   string `json:"search_root"`
			DefaultDir   string `json:"default_dir"`
			BwDefaultDir string `json:"bw_default_dir"`
			Connected    bool   `json:"connected"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return presetStatusMsg{err: fmt.Errorf("preset-status-json: %w", err)}
		}
		return presetStatusMsg{
			presetsDir: v.PresetsDir, searchRoot: v.SearchRoot,
			defaultDir: v.DefaultDir, bwDefaultDir: v.BwDefaultDir,
			connected: v.Connected,
		}
	}
}

type schwungInfoMsg struct {
	reachable bool
	installed bool
	version   string
	latest    string
	err       error
}

func fetchSchwungInfo() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("schwung-status")
		if err != nil {
			return schwungInfoMsg{err: err}
		}
		var v struct {
			Reachable bool   `json:"reachable"`
			Installed bool   `json:"installed"`
			Version   string `json:"version"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return schwungInfoMsg{err: fmt.Errorf("schwung-status: %w", err)}
		}
		latest := ""
		if lout, lerr := runQuick("schwung-latest"); lerr == nil {
			var lv struct {
				Version string `json:"version"`
			}
			if json.Unmarshal(lout, &lv) == nil {
				latest = lv.Version
			}
		}
		return schwungInfoMsg{reachable: v.Reachable, installed: v.Installed, version: v.Version, latest: latest}
	}
}

type bitwigMoveStatusMsg struct {
	bitwig      bool
	bitwigBin   string
	controllers bool
	native      bool
	schwung     bool
	onDevice    string
	err         error
}

func fetchBitwigMoveStatus() tea.Cmd {
	return func() tea.Msg {
		out, err := runQuick("bitwig-move-status")
		if err != nil {
			return bitwigMoveStatusMsg{err: err}
		}
		var v struct {
			Bitwig      bool   `json:"bitwig"`
			BitwigBin   string `json:"bitwig_bin"`
			Controllers bool   `json:"controllers"`
			Native      bool   `json:"native"`
			Schwung     bool   `json:"schwung"`
			OnDevice    string `json:"onDevice"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return bitwigMoveStatusMsg{err: fmt.Errorf("bitwig-move-status: %w", err)}
		}
		return bitwigMoveStatusMsg{bitwig: v.Bitwig, bitwigBin: v.BitwigBin, controllers: v.Controllers,
			native: v.Native, schwung: v.Schwung, onDevice: v.OnDevice}
	}
}

type bitwigRunningMsg struct {
	running bool
	err     error
}

func bitwigRunningCmd() tea.Cmd {
	return tea.Tick(time.Second, func(time.Time) tea.Msg {
		out, err := runQuick("bitwig-running")
		if err != nil {
			return bitwigRunningMsg{err: err}
		}
		var v struct {
			Running bool `json:"running"`
		}
		if err := json.Unmarshal(out, &v); err != nil {
			return bitwigRunningMsg{err: fmt.Errorf("bitwig-running: %w", err)}
		}
		return bitwigRunningMsg{running: v.Running}
	})
}
