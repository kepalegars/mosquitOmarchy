package main

import (
	"path/filepath"
	"strings"
	"time"

	"github.com/charmbracelet/bubbles/key"
	tea "github.com/charmbracelet/bubbletea"
	tuikit "mosquitomarchy.local/tui-kit"
)

func (m model) newSettingsPicker() navPicker {
	return newNavPicker("Settings", m.settingsItemsWithPending()).
		SetHelpKeys(
			key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "toggle / select")),
			key.NewBinding(key.WithKeys("left", "right"), key.WithHelp("←/→", "change value")),
		)
}

func (m model) settingsItemsWithPending() []tuikit.PickerItem {
	items := settingsItems(m.status)
	for i := range items {
		switch items[i].Value {
		case "hide_converted":
			if p, ok := m.settingsPending["hide_converted"]; ok {
				items[i].Display = "Hide sets converted to Bitwig: " + onOffLabel(p == "on")
			}
		case "open_als_ydotool":
			if p, ok := m.settingsPending["open_als_ydotool"]; ok {
				items[i].Display = "Open the converted .als directly with Bitwig using ydotool: " + onOffLabel(p == "on")
			}
		case "switch_file_picker":
			if p, ok := m.settingsPending["switch_file_picker"]; ok {
				label := "Default"
				if p == "superfile" {
					label = "Superfile"
				}
				items[i].Display = "File picker: " + label
			}
		}
	}
	return items
}

func onOffLabel(on bool) string {
	if on {
		return "On"
	}
	return "Off"
}

func (m model) settingTargetMatchesStatus(row, target string) bool {
	switch row {
	case "hide_converted":
		return (target == "on") == m.status.HideConverted
	case "open_als_ydotool":
		return (target == "on") == m.status.OpenAlsYdotool
	case "switch_file_picker":
		return target == m.status.FilePicker
	}
	return false
}

func (m *model) settleSettingsPending() {
	for row, target := range m.settingsPending {
		if m.settingTargetMatchesStatus(row, target) {
			delete(m.settingsPending, row)
		}
	}
}

func (m *model) applySettingPending(row string) tea.Cmd {
	target, ok := m.settingsPending[row]
	if !ok {
		return nil
	}
	switch row {
	case "hide_converted":
		if (target == "on") == m.status.HideConverted {
			delete(m.settingsPending, row)
			return nil
		}
		return fireToast("setting saved", "toggle-hide-converted")
	case "open_als_ydotool":
		if (target == "on") == m.status.OpenAlsYdotool {
			delete(m.settingsPending, row)
			return nil
		}
		return fireToast("setting saved", "toggle-open-als-ydotool")
	case "switch_file_picker":
		if target == m.status.FilePicker {
			delete(m.settingsPending, row)
			return nil
		}
		if target == "superfile" && !m.status.SuperfileInstalled {
			delete(m.settingsPending, row)
			m.push(scrSuperfileInstallConfirm)
			return m.enterCmd()
		}
		return setFilePickerAndRefetch(target)
	}
	return nil
}

func (m *model) applyAllPending() tea.Cmd {
	var cmds []tea.Cmd
	for row := range m.settingsPending {
		if c := m.applySettingPending(row); c != nil {
			cmds = append(cmds, c)
		}
	}
	return tea.Batch(cmds...)
}

func (m *model) applyAllPendingExcept(except string) tea.Cmd {
	delete(m.settingsPending, except)
	var cmds []tea.Cmd
	for row := range m.settingsPending {
		if c := m.applySettingPending(row); c != nil {
			cmds = append(cmds, c)
		}
	}
	return tea.Batch(cmds...)
}

func (m *model) rebuildSettingsPicker() {
	sidx := m.settingsPicker.Index()
	open, query := m.settingsPicker.Searching(), m.settingsPicker.SearchQuery()
	m.settingsPicker = m.newSettingsPicker().SetSize(m.contentSize())
	m.settingsPicker = m.settingsPicker.WithSearchState(open, query).SelectIndex(sidx)
}

func (m *model) cycleSetting() (tea.Model, tea.Cmd) {
	row := m.settingsPicker.SelectedValue()
	if m.settingsPending == nil {
		m.settingsPending = map[string]string{}
	}
	switch row {
	case "hide_converted":
		cur := m.status.HideConverted
		if p, ok := m.settingsPending[row]; ok {
			cur = p == "on"
		}
		m.settingsPending[row] = boolTarget(!cur)
	case "open_als_ydotool":
		cur := m.status.OpenAlsYdotool
		if p, ok := m.settingsPending[row]; ok {
			cur = p == "on"
		}
		m.settingsPending[row] = boolTarget(!cur)
	case "switch_file_picker":
		cur := m.status.FilePicker
		if p, ok := m.settingsPending[row]; ok {
			cur = p
		}
		if cur == "superfile" {
			m.settingsPending[row] = "default"
		} else {
			m.settingsPending[row] = "superfile"
		}
	default:
		return *m, nil
	}
	m.rebuildSettingsPicker()
	m.settingsDwellSeq++
	seq := m.settingsDwellSeq
	rowID := row
	return *m, tea.Tick(settingsDwell, func(time.Time) tea.Msg {
		return settingsDwellMsg{row: rowID, seq: seq}
	})
}

func boolTarget(on bool) string {
	if on {
		return "on"
	}
	return "off"
}

func (m *model) enterCmd() tea.Cmd {
	switch m.top() {
	case scrMain:
		m.loading = true
		return fetchStatus()
	case scrSettings:
		m.settingsPicker = m.newSettingsPicker().SetSize(m.contentSize())
		return nil
	case scrAbletonVersion:
		m.loading = true
		return fetchAbletonExes()
	case scrBundlePick:
		m.loading = true
		return fetchBundles()
	case scrAddress:
		m.addressInput = tuikit.NewTextInput("Move address number (1…99, empty = move.local)", m.status.Address)
		return m.addressInput.Init()
	case scrRoutePick:
		m.routePicker = newNavPicker("Convert to:", []tuikit.PickerItem{
			{Display: "Bitwig (Ableton → Bitwig)", Value: "bitwig"},
			{Display: "MIDI", Value: "midi"},
			{Display: ".ablbundle to .als auto converter (beta)", Value: "als"},
		}).SetSize(m.contentSize())
		return nil
	case scrClearAlsConfirm:
		m.confirm = tuikit.NewConfirm("Delete all items in the als working folder? This can't be undone.", "No", "Yes, delete")
		return nil
	case scrSuperfileInstallConfirm:
		m.confirm = tuikit.NewConfirm(
			"Superfile isn't installed. Install it now (pacman, official repo — opens a terminal for the sudo password) and switch to it?",
			"No", "Yes, install")
		return nil
	case scrBundleEmptyConfirm:
		m.confirm = tuikit.NewConfirm("No set found — point to a specific file instead?", "No", "Yes")
		return nil
	case scrAbletonConflictConfirm:
		m.confirm = tuikit.NewConfirm(
			"Ableton is already open. The conversion needs it closed — continuing will force-quit Ableton, so any unsaved work is lost.\n\nSave your project in Ableton first, then continue.",
			"No", "Yes, close it").WithExtra("Re-check", "r")
		return nil
	case scrAbletonCloseRetryConfirm:
		m.confirm = tuikit.NewConfirm(
			"Ableton is still open after the close wait timed out. Save your project, close Ableton (it will otherwise be force-quit), then continue.",
			"Cancel", "Continue")
		return nil
	case scrConvertRetryConfirm:
		m.confirm = tuikit.NewConfirm(
			"The conversion stopped partway. Retry it?",
			"Cancel", "Retry")
		return nil
	case scrNoAlsConfirm:
		m.confirm = tuikit.NewConfirm(
			"Ableton closed but no new .als was saved — the project may not have been exported into the als working folder. Close Ableton and make sure it saved, then retry?",
			"Cancel", "Retry")
		return nil
	case scrConvertPresetSource:
		m.convertPresetPckr = newNavPicker("What kind of preset?", []tuikit.PickerItem{
			{Display: "An Ableton Live preset (.adg)", Value: "ableton"},
			{Display: "A Bitwig preset (.bwpreset)", Value: "bitwig"},
		}).SetSize(m.contentSize())
		return fetchPresetStatus()
	case scrConvertPresetPicking:
		m.loading = true
		pickAction, pickDir := "pick-adg", m.presetPickDir
		if m.presetKind == "bitwig" {
			pickAction, pickDir = "pick-bwpreset", m.presetBwPickDir
		}
		if m.status.FilePicker == "superfile" && m.status.SuperfileInstalled {
			if pickDir != "" {
				return pickViaSuperfileEmbedded(pickAction, pickDir)
			}
			return fetchPresetStatus()
		}
		return fetchPath(pickAction, pickAction)
	case scrConvertPresetAddMore:
		m.confirm = tuikit.NewConfirm(
			"Added "+filepath.Base(m.presetFiles[len(m.presetFiles)-1])+".\n\nConvert now, or add another preset?",
			"Convert now", "Add another")
		return nil
	case scrPresetUploadConfirm:
		m.confirm = tuikit.NewConfirm(
			"Preset converted. Open the Move Manager to upload it to the Move?",
			"Cancel", "Yes, open")
		return nil
	case scrPresetNoMove:
		m.presetNoMovePicker = newNavPicker("Preset converted — Move not connected", []tuikit.PickerItem{
			{Display: "Refresh connection status", Value: "refresh"},
			{Display: "Back to the main menu", Value: "main"},
		}).SetSize(m.contentSize())
		return nil
	case scrSchwungMenu:
		m.loading = true
		return fetchSchwungInfo()
	case scrSchwungUninstallConfirm:
		m.confirm = tuikit.NewConfirm(
			"Remove Schwung from the Move?\n\nInstalled modules keep working until removed separately.",
			"No", "Yes, remove")
		return nil
	case scrBitwigRoutes:
		m.loading = true
		return fetchBitwigMoveStatus()
	case scrBitwigMenu:
		m.loading = true
		return fetchBitwigMoveStatus()
	case scrBitwigNativeMenu:
		m.loading = true
		return fetchBitwigMoveStatus()
	case scrBitwigGateConfirm:
		switch m.bitwigGate {
		case "connect":
			m.confirm = tuikit.NewConfirm(
				"The Move is not connected.\n\nPlug it in over USB, then press Yes to check again.",
				"Cancel", "Check again")
		case "schwung":
			m.confirm = tuikit.NewConfirm(
				"Schwung is not installed on the Move.\n\nThe Schwung route builds its Move module with Schwung. Install Schwung now?",
				"Skip", "Install Schwung")
		default:
			m.confirm = tuikit.NewConfirm(
				"The other Bitwig route is installed.\n\nBitwig loads every controller script, so installing this route removes the other one. Continue?",
				"Cancel", "Replace")
		}
		return nil
	case scrBitwigNativeUninstallConfirm:
		m.confirm = tuikit.NewConfirm(
			"Remove the native Move controller from Bitwig Studio?\n\nThis only removes Pikub's script; the Move device is untouched.",
			"Keep", "Remove")
		return nil
	case scrBitwigUninstallConfirm:
		m.confirm = tuikit.NewConfirm(
			"Remove the Move controller scripts from Bitwig Studio?\n\nThe module stays on the Move (remove it in the Schwung Manager).",
			"Keep", "Remove")
		return nil
	case scrBitwigModuleUninstallConfirm:
		m.confirm = tuikit.NewConfirm(
			"Remove the Move Bitwig module from the Move device?\n\n"+
				"This runs over ssh to the Move in a visible terminal. On-device detection\n"+
				"needs ssh; if ssh is unavailable the module is removed directly with\n"+
				"rm -rf /data/UserData/schwung/modules/overtake/move-bitwig.",
			"Cancel", "Remove")
		return nil
	case scrBitwigTipConfirm:
		m.confirm = tuikit.NewConfirm(
			"Open Bitwig to set up the controller in Settings?",
			"No", "Yes")
		return nil
	case scrBitwigTipWait:
		m.bitwigSawRunning = false
		m.tipInfo = tuikit.NewInfo(bitwigTipText(m.bitwigTipRoute, false)).SetSize(m.contentSize())
		return bitwigRunningCmd()
	case scrBitwigGuide:
		m.tipInfo = tuikit.NewInfo(bitwigTipText(m.bitwigTipRoute, true)).SetSize(m.contentSize())
		return nil
	case scrQuitConfirm:
		m.confirm = tuikit.NewConfirm("Quit mosquito Move Manager?", "No", "Yes")
		return nil
	case scrConverting, scrManagerWait, scrWorkingDirRunning,
		scrPresetConverting, scrSchwungInstalling, scrSchwungUninstalling,
		scrBitwigInstalling, scrBitwigUninstalling, scrBitwigModuleUninstalling,
		scrBitwigNativeUninstalling:
		return nil
	}
	return nil
}

func (m model) updateScreen(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch m.top() {

	case scrMain:
		if km, ok := msg.(tea.KeyMsg); ok && km.String() == "r" {
			m.loading = true
			return m, fetchStatus()
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.push(scrQuitConfirm)
				return m, m.enterCmd()
			}
			return m.handleMainChoice(res.Value)
		}
		var cmd tea.Cmd
		m.mainPicker, cmd = m.mainPicker.Update(msg)
		return m, cmd

	case scrSettings:
		if dm, ok := msg.(settingsDwellMsg); ok {
			if m.top() != scrSettings || dm.seq != m.settingsDwellSeq {
				return m, nil
			}
			return m, m.applySettingPending(dm.row)
		}
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				cmd := m.applyAllPending()
				if m.top() == scrSettings {
					m.pop()
				}
				return m, tea.Batch(cmd, m.enterCmd())
			}
			applyCmd := m.applyAllPendingExcept(res.Value)
			mm, cmd := m.handleSettingsChoice(res.Value)
			return mm, tea.Batch(applyCmd, cmd)
		}
		if _, ok := msg.(tuikit.PickerSortMsg); ok {
			return m.cycleSetting()
		}
		before := m.settingsPicker.SelectedValue()
		var cmd tea.Cmd
		m.settingsPicker, cmd = m.settingsPicker.Update(msg)
		after := m.settingsPicker.SelectedValue()
		var applyCmd tea.Cmd
		if before != "" && before != after {
			applyCmd = m.applySettingPending(before)
		}
		return m, tea.Batch(cmd, applyCmd)

	case scrAbletonVersion:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.loading = true
			return m, runFireAndForget("Ableton version set", "select-ableton-version", res.Value)
		}
		var cmd tea.Cmd
		m.abletonPicker, cmd = m.abletonPicker.Update(msg)
		return m, cmd

	case scrBundlePick:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.pendingBundle = res.Value
			m.push(scrRoutePick)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.bundlePicker, cmd = m.bundlePicker.Update(msg)
		return m, cmd

	case scrRoutePick:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			return m.startConvert(res.Value)
		}
		var cmd tea.Cmd
		m.routePicker, cmd = m.routePicker.Update(msg)
		return m, cmd

	case scrAddress:
		if res, ok := msg.(tuikit.InputResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.pop()
			return m, tea.Batch(m.enterCmd(), runFireAndForget("address saved", "set-address", res.Value))
		}
		var cmd tea.Cmd
		m.addressInput, cmd = m.addressInput.Update(msg)
		return m, cmd

	case scrClearAlsConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if !res.Yes {
				return m, m.enterCmd()
			}
			return m, tea.Batch(m.enterCmd(), runFireAndForget("als folder cleared", "clear-als"))
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrConvertPresetSource:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled {
				m.pop()
				return m, m.enterCmd()
			}
			m.presetKind = res.Value // "ableton" (.adg) or "bitwig" (.bwpreset)
			m.presetFiles = nil
			m.replace(scrConvertPresetPicking)
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.convertPresetPckr, cmd = m.convertPresetPckr.Update(msg)
		return m, cmd

	case scrConvertPresetPicking:
		if km, ok := msg.(tea.KeyMsg); ok {
			if km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l" || km.String() == "ctrl+c" {
				m.presetFiles = nil
				m.nav = []screen{scrMain}
				m.toast, _ = m.toast.SetWarn("preset selection canceled")
				return m, m.enterCmd()
			}
		}
		return m, nil

	case scrConvertPresetAddMore:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled {
				m.presetFiles = nil
				m.nav = []screen{scrMain}
				m.toast, _ = m.toast.SetWarn("preset selection canceled")
				return m, m.enterCmd()
			}
			if res.Yes { // "Add another"
				m.replace(scrConvertPresetPicking)
				return m, m.enterCmd()
			}
			action, title := "convert-preset", "Converting preset"
			if m.presetKind == "bitwig" {
				action, title = "convert-bwpreset", "Converting Bitwig preset"
			}
			args := []string{action}
			args = append(args, m.presetFiles...)
			m.replace(scrPresetConverting)
			m.loading = true
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start(title, actionsBin(), args...)
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPresetUploadConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.presetUploadSawRunning = false
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			m.replace(scrPresetUpload)
			m.presetUploadSawRunning = false
			return m, tea.Batch(openMoveManagerCmd(), managerPollCmd())
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrPresetUpload:
		if pr, ok := msg.(managerPollResultMsg); ok {
			return m.handlePresetUploadPoll(pr)
		}
		if km, ok := msg.(tea.KeyMsg); ok &&
			(km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l" || km.String() == "ctrl+c") {
			m.presetUploadSawRunning = false
			m.nav = []screen{scrMain}
			return m, tea.Batch(m.enterCmd(), runSilent("raise-own-window"))
		}
		return m, nil

	case scrPresetNoMove:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "main" {
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			if res.Value == "refresh" {
				m.loading = true
				return m, fetchStatus()
			}
		}
		var cmd tea.Cmd
		m.presetNoMovePicker, cmd = m.presetNoMovePicker.Update(msg)
		return m, cmd

	case scrPresetConverting:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			return m.handlePresetConvertDone(done)
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.presetFiles = nil
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrSchwungMenu:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				m.pop()
				return m, m.enterCmd()
			}
			return m.handleSchwungChoice(res.Value)
		}
		var cmd tea.Cmd
		m.schwungPicker, cmd = m.schwungPicker.Update(msg)
		return m, cmd

	case scrSchwungInstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err != nil {
				return m, nil // stay on the log; esc/enter leave
			}
			m.pop() // back to the Schwung menu
			if m.bitwigAfterSchwung {
				m.bitwigAfterSchwung = false
				m.schwungInstalled = true
				route := m.bitwigPendingInstall
				m.bitwigPendingInstall = ""
				return m.requestBitwigInstall(route)
			}
			m.toast, _ = m.toast.SetOK("Schwung installed — now set up through the Schwung Manager")
			return m, tea.Batch(m.enterCmd(), fetchStatus())
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.bitwigAfterSchwung = false
				m.bitwigPendingInstall = ""
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrSchwungUninstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			m.push(scrSchwungUninstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Uninstalling Schwung", actionsBin(), "schwung-uninstall")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrSchwungUninstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err != nil {
				return m, nil
			}
			m.nav = []screen{scrMain}
			m.toast, _ = m.toast.SetOK("Schwung uninstalled from the Move")
			return m, tea.Batch(m.enterCmd(), fetchStatus())
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrBitwigRoutes:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				m.pop()
				return m, m.enterCmd()
			}
			return m.handleBitwigRoutesChoice(res.Value)
		}
		var cmd tea.Cmd
		m.bitwigRoutesPicker, cmd = m.bitwigRoutesPicker.Update(msg)
		return m, cmd

	case scrBitwigMenu:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				m.pop()
				return m, m.enterCmd()
			}
			return m.handleBitwigChoice(res.Value)
		}
		var cmd tea.Cmd
		m.bitwigPicker, cmd = m.bitwigPicker.Update(msg)
		return m, cmd

	case scrBitwigNativeMenu:
		if res, ok := msg.(tuikit.PickerResultMsg); ok {
			if res.Canceled || res.Value == "back" {
				m.pop()
				return m, m.enterCmd()
			}
			return m.handleBitwigNativeChoice(res.Value)
		}
		var cmd tea.Cmd
		m.bitwigNativePicker, cmd = m.bitwigNativePicker.Update(msg)
		return m, cmd

	case scrBitwigGateConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			gate := m.bitwigGate
			m.bitwigGate = ""
			m.pop()
			if res.Canceled || (!res.Yes && gate != "schwung") {
				m.bitwigPendingInstall = ""
				m.bitwigAfterSchwung = false
				return m, m.enterCmd()
			}
			if !res.Yes {
				return m.startBitwigInstall(m.bitwigPendingInstall)
			}
			switch gate {
			case "connect":
				m.bitwigRecheckInstall = true
				return m, fetchStatus()
			case "schwung":
				m.bitwigAfterSchwung = true
				m.push(scrSchwungInstalling)
				m.runner = tuikit.NewRunner().SetSize(m.contentSize())
				var cmd tea.Cmd
				m.runner, cmd = m.runner.Start("Installing Schwung", actionsBin(), "schwung-install")
				return m, cmd
			default:
				return m.startBitwigInstall(m.bitwigPendingInstall)
			}
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrBitwigNativeUninstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			m.pop()
			m.push(scrBitwigNativeUninstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Removing the native controller", actionsBin(), "bitwig-move-native-uninstall")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrBitwigNativeUninstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			m.pop() // back to the native menu, on success or failure
			if done.Err != nil {
				m.toast, _ = m.toast.SetErr(done.Err.Error())
				return m, tea.Batch(m.enterCmd(), fetchStatus())
			}
			m.toast, _ = m.toast.SetOK("native controller removed")
			return m, tea.Batch(m.enterCmd(), fetchStatus())
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrBitwigInstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err != nil {
				return m, nil // stay on the log; esc/enter leave
			}
			m.pop() // back to the Bitwig menu
			m.push(scrBitwigTipConfirm)
			return m, m.enterCmd()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrBitwigUninstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			m.pop()
			m.push(scrBitwigUninstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Removing controller scripts", actionsBin(), "bitwig-move-uninstall")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrBitwigUninstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			m.pop() // back to the Bitwig menu, on success or failure
			if done.Err != nil {
				m.toast, _ = m.toast.SetErr(done.Err.Error())
				return m, tea.Batch(m.enterCmd(), fetchStatus())
			}
			m.toast, _ = m.toast.SetOK("controller scripts removed")
			return m, tea.Batch(m.enterCmd(), fetchStatus())
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrBitwigModuleUninstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop() // back to the Bitwig menu
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			m.push(scrBitwigModuleUninstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Removing the Move module", actionsBin(), "bitwig-move-uninstall-module")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrBitwigModuleUninstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			m.pop() // back to the Bitwig menu, on success or failure
			if done.Err != nil {
				m.toast, _ = m.toast.SetErr(done.Err.Error())
				return m, tea.Batch(m.enterCmd(), fetchStatus())
			}
			m.toast, _ = m.toast.SetOK("Move module removal done — check the terminal for ssh output")
			return m, tea.Batch(m.enterCmd(), fetchStatus())
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.pop() // back to the Bitwig menu
				return m, tea.Batch(m.enterCmd(), fetchStatus())
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrBitwigTipConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			m.push(scrBitwigTipWait)
			return m, tea.Batch(m.enterCmd(), runSilent("open-bitwig"))
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrBitwigTipWait:
		if km, ok := msg.(tea.KeyMsg); ok {
			if km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l" || km.String() == "ctrl+c" {
				m.bitwigSawRunning = false
				m.pop()
				return m, m.enterCmd()
			}
		}
		return m, bitwigRunningCmd()

	case scrBitwigGuide:
		if _, ok := msg.(tuikit.InfoDismissedMsg); ok {
			m.pop()
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.tipInfo, cmd = m.tipInfo.Update(msg)
		return m, cmd

	case scrSuperfileInstallConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Canceled || !res.Yes {
				return m, m.enterCmd()
			}
			m.push(scrSuperfileInstalling)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Installing superfile", actionsBin(), "ensure-superfile")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrSuperfileInstalling:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err == nil {
				m.nav = []screen{scrMain, scrSettings}
				m.toast, _ = m.toast.SetOK("superfile installed — file picker set to Superfile")
				return m, setFilePickerAndRefetch("superfile")
			}
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrQuitConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Yes {
				m.quit = true
				return m, tea.Quit
			}
			m.pop()
			return m, m.enterCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrBundleEmptyConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.pop()
				return m, m.enterCmd()
			}
			if m.status.FilePicker == "superfile" && m.status.SuperfileInstalled {
				return m, pickBundleFileViaSuperfileEmbedded()
			}
			m.loading = true
			return m, fetchPath("pick-file", "pick-file")
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrAbletonConflictConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Extra {
				m.loading = true
				return m, checkAbletonConflictCmd()
			}
			if res.Canceled || !res.Yes {
				m.nav = []screen{scrMain}
				m.toast, _ = m.toast.SetWarn("canceled — an existing Ableton instance is still open")
				return m, m.enterCmd()
			}
			m.push(scrAbletonClosing)
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Closing Ableton", actionsBin(), "close-ableton-and-wait")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrAbletonClosing:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err != nil {
				m.push(scrAbletonCloseRetryConfirm)
				return m, m.enterCmd()
			}
			return m.startAbletonConversion()
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.nav = []screen{scrMain}
				m.toast, _ = m.toast.SetWarn("Ableton close wait canceled")
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrBitwigOpening:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			if done.Err == nil {
				return m.enterDiscretion(extractBitwigPID(m.runner.Output()))
			}
			return m, nil
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.quit = true
				return m, tea.Quit
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrConverting, scrWorkingDirRunning:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			return m.handleRunnerDone(done)
		}
		if km, ok := msg.(tea.KeyMsg); ok && (km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l") {
			if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.runner.Done() {
				m.runner.Cancel()
			}
			if m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
				m.pop()
				return m, m.enterCmd()
			}
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrManagerWait:
		if done, ok := msg.(tuikit.RunnerDoneMsg); ok {
			return m.handleRunnerDone(done)
		}
		if pr, ok := msg.(managerPollResultMsg); ok {
			return m.handleManagerPoll(pr)
		}
		if km, ok := msg.(tea.KeyMsg); ok {
			if km.String() == "esc" || km.String() == "h" || km.String() == "q" || km.String() == "enter" || km.String() == "l" {
				if (km.String() == "esc" || km.String() == "h" || km.String() == "q") && !m.managerWaiting && !m.runner.Done() {
					m.runner.Cancel()
				}
				if m.managerWaiting || m.runner.Done() || km.String() == "esc" || km.String() == "h" || km.String() == "q" {
					m.managerWaiting = false
					m.pop()
					m.toast, _ = m.toast.SetOK("stopped waiting — the Move Manager stays open")
					return m, m.enterCmd()
				}
				return m, nil
			}
		}
		if m.managerWaiting {
			return m, nil
		}
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Update(msg)
		return m, cmd

	case scrManagerDownloadConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			m.pop()
			if res.Yes {
				return m, tea.Batch(managerPollCmd(), runSilent("close-manager"))
			}
			return m, managerPollCmd()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrAbletonCloseRetryConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.nav = []screen{scrMain}
				m.toast, _ = m.toast.SetWarn("canceled — Ableton is still open")
				return m, m.enterCmd()
			}
			m.pop()
			m.runner = tuikit.NewRunner().SetSize(m.contentSize())
			var cmd tea.Cmd
			m.runner, cmd = m.runner.Start("Closing Ableton", actionsBin(), "close-ableton-and-wait")
			return m, cmd
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd

	case scrConvertRetryConfirm, scrNoAlsConfirm:
		if res, ok := msg.(tuikit.ConfirmResultMsg); ok {
			if res.Canceled || !res.Yes {
				m.nav = []screen{scrMain}
				return m, m.enterCmd()
			}
			return m.restartAbletonConversion()
		}
		var cmd tea.Cmd
		m.confirm, cmd = m.confirm.Update(msg)
		return m, cmd
	}
	return m, nil
}

func (m model) handleMainChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "refresh":
		m.loading = true
		return m, fetchStatus()
	case "address":
		m.push(scrAddress)
		return m, m.enterCmd()
	case "manager":
		if !m.status.Connected {
			m.toast, _ = m.toast.SetWarn("Move not connected — change address or plug in USB")
			return m, nil
		}
		m.push(scrManagerWait)
		m.managerWaiting = false
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Start("Opening the Move Manager", actionsBin(), "open-manager")
		return m, cmd
	case "convert":
		m.push(scrBundlePick)
		return m, m.enterCmd()
	case "convert_preset":
		m.push(scrConvertPresetSource)
		return m, m.enterCmd()
	case "schwung":
		if !m.status.Connected {
			m.toast, _ = m.toast.SetWarn("Move not connected — plug it in to manage Schwung")
			return m, nil
		}
		m.push(scrSchwungMenu)
		return m, m.enterCmd()
	case "bitwig_move":
		m.push(scrBitwigRoutes)
		return m, m.enterCmd()
	case "settings":
		m.push(scrSettings)
		return m, m.enterCmd()
	case "quit":
		m.push(scrQuitConfirm)
		return m, m.enterCmd()
	}
	return m, nil
}

func (m model) handleSettingsChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "hide_converted":
		return m, fireToast("setting saved", "toggle-hide-converted")
	case "open_als_ydotool":
		return m, fireToast("setting saved", "toggle-open-als-ydotool")
	case "ableton_version":
		m.push(scrAbletonVersion)
		return m, m.enterCmd()
	case "working_dir":
		m.push(scrWorkingDirRunning)
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Start("Changing working directory", actionsBin(), "change-working-dir")
		return m, cmd
	case "switch_file_picker":
		if m.status.FilePicker == "superfile" {
			return m, setFilePickerAndRefetch("default")
		}
		if m.status.SuperfileInstalled {
			return m, setFilePickerAndRefetch("superfile")
		}
		m.push(scrSuperfileInstallConfirm)
		return m, m.enterCmd()
	case "clear_als":
		m.push(scrClearAlsConfirm)
		return m, m.enterCmd()
	}
	return m, nil
}

func (m model) startConvert(route string) (tea.Model, tea.Cmd) {
	m.pendingRoute = route
	if route == "midi" {
		m.replace(scrConverting)
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Start("Exporting to MIDI", actionsBin(), "export-midi", m.pendingBundle)
		return m, cmd
	}
	if route == "als" {
		m.replace(scrConverting)
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Start("Converting to .als (beta)", actionsBin(), "export-als", m.pendingBundle)
		return m, cmd
	}
	m.loading = true
	return m, checkAbletonConflictCmd()
}

func (m model) startConversionCmd() (tea.Model, tea.Cmd) {
	m.runner = tuikit.NewRunner().SetSize(m.contentSize())
	var cmd tea.Cmd
	m.runner, cmd = m.runner.Start("Converting to Bitwig", actionsBin(), "open-ableton-route", m.pendingBundle)
	return m, cmd
}

func (m model) startAbletonConversion() (tea.Model, tea.Cmd) {
	m.nav = []screen{scrMain, scrConverting}
	m.pendingRoute = "bitwig"
	return m.startConversionCmd()
}

func (m model) restartAbletonConversion() (tea.Model, tea.Cmd) {
	m.pop() // drop the retry confirm, land back on scrConverting
	return m.startConversionCmd()
}

func (m model) handleRunnerDone(done tuikit.RunnerDoneMsg) (tea.Model, tea.Cmd) {
	switch m.top() {
	case scrManagerWait:
		if done.Err != nil {
			return m, nil // stay, showing why the opener failed; esc leaves
		}
		m.managerWaiting = true
		m.managerPrompted = ""
		return m, managerPollCmd()
	case scrConverting:
		return m.handleConvertDone(done)
	default:
		return m, nil // scrWorkingDirRunning et al: stay on the finished log
	}
}

func (m model) handleConvertDone(done tuikit.RunnerDoneMsg) (tea.Model, tea.Cmd) {
	// export-midi's output never will, so this is a no-op there. A non-empty
	if alsPath, found := extractAlsPath(m.runner.Output()); found && alsPath != "" {
		m.pendingAls = alsPath
		m.push(scrBitwigOpening)
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		var cmd tea.Cmd
		m.runner, cmd = m.runner.Start("Opening in Bitwig", actionsBin(), "finish-bitwig-open", m.pendingBundle, m.pendingAls)
		return m, cmd
	}
	if m.pendingRoute == "bitwig" {
		if done.Err != nil && runnerExitCode(done.Err) != 2 {
			m.push(scrConvertRetryConfirm)
			return m, m.enterCmd()
		}
		m.push(scrNoAlsConfirm)
		return m, m.enterCmd()
	}
	if done.Err != nil {
		return m, nil // midi/.als beta failed: stay on the log; esc/enter leave
	}
	return m, nil // nothing to open in Bitwig -- stay showing the log; esc/enter to leave
}

func (m model) handlePresetUploadPoll(p managerPollResultMsg) (tea.Model, tea.Cmd) {
	if p.err != nil {
		return m, managerPollCmd() // transient (Manager may still be launching)
	}
	if p.running {
		m.presetUploadSawRunning = true
		return m, managerPollCmd()
	}
	if !m.presetUploadSawRunning {
		return m, managerPollCmd()
	}
	m.presetUploadSawRunning = false
	m.nav = []screen{scrMain}
	m.toast, _ = m.toast.SetOK("Move Manager closed — back to the menu")
	return m, tea.Batch(m.enterCmd(), runSilent("raise-own-window"))
}

func (m model) handleManagerPoll(p managerPollResultMsg) (tea.Model, tea.Cmd) {
	if p.err != nil {
		m.toast, _ = m.toast.SetWarn("manager poll failed: " + p.err.Error())
		return m, managerPollCmd() // transient (manager may not be up yet) — keep polling
	}
	if !p.running {
		m.managerWaiting = false
		m.loading = true
		m.replace(scrBundlePick)
		return m, finishManagerAndList()
	}
	if p.newest != "" && p.newest != m.managerPrompted {
		m.managerPrompted = p.newest
		m.confirm = tuikit.NewConfirm(
			filepath.Base(p.newest)+" finished downloading on the Move — close the Manager and continue?",
			"Keep waiting", "Close & continue")
		m.push(scrManagerDownloadConfirm)
		return m, runSilent("raise-own-window")
	}
	return m, managerPollCmd()
}

func (m model) handleSchwungChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "install":
		m.push(scrSchwungInstalling)
		m.loading = true
		m.runner = tuikit.NewRunner().SetSize(m.contentSize())
		var cmd tea.Cmd
		title := "Installing Schwung"
		if m.schwungInstalled {
			title = "Updating Schwung"
		}
		m.runner, cmd = m.runner.Start(title, actionsBin(), "schwung-install")
		return m, cmd
	case "open":
		return m, openSchwungManagerCmd()
	case "uninstall":
		m.push(scrSchwungUninstallConfirm)
		return m, m.enterCmd()
	}
	return m, nil
}

func bitwigTipText(route string, guide bool) string {
	controller := "Move"
	if route == "native" {
		controller = "Move for Bitwig"
	}
	lines := []string{
		"In Bitwig: Settings → Controllers → Add Controller →",
		tuikit.StyleAccent.Render("choose vendor  Ableton , then controller  " + controller + " ."),
		"",
		"Then select the MIDI ports  midiin4 / midiou4  (the Move).",
		"",
		"Restart Bitwig (or rescan Controllers) after installing so the",
		"Ableton vendor and Move controller show up.",
	}
	if guide {
		lines = append(lines, "",
			"No MIDI ports listed? The Move must be plugged in over USB —",
			"Wi-Fi/Schwung alone exposes no MIDI ports to Bitwig.")
	} else {
		lines = append(lines, "", "Close Bitwig to return to the menu, or esc/h/q (enter/l) to go back now.")
	}
	return strings.Join(lines, "\n")
}

func (m model) handleBitwigRoutesChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "schwung_route":
		m.push(scrBitwigMenu)
		return m, m.enterCmd()
	case "native_route":
		m.push(scrBitwigNativeMenu)
		return m, m.enterCmd()
	}
	return m, nil
}

func (m model) handleBitwigNativeChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "guide":
		m.bitwigTipRoute = "native"
		m.push(scrBitwigGuide)
		return m, m.enterCmd()
	case "install":
		return m.requestBitwigInstall("native")
	case "uninstall":
		m.push(scrBitwigNativeUninstallConfirm)
		return m, m.enterCmd()
	}
	return m, nil
}

func (m model) requestBitwigInstall(route string) (tea.Model, tea.Cmd) {
	m.bitwigPendingInstall = route
	gate := ""
	switch {
	case !m.status.Connected:
		gate = "connect"
	case route == "schwung" && !m.schwungInstalled:
		gate = "schwung"
	case route == "schwung" && m.bitwigNative:
		gate = "override"
	case route == "native" && m.bitwigControllers:
		gate = "override"
	}
	if gate == "" {
		return m.startBitwigInstall(route)
	}
	m.bitwigGate = gate
	m.push(scrBitwigGateConfirm)
	return m, m.enterCmd()
}

func (m model) startBitwigInstall(route string) (tea.Model, tea.Cmd) {
	m.bitwigPendingInstall = ""
	m.bitwigRecheckInstall = false
	m.bitwigTipRoute = route
	m.push(scrBitwigInstalling)
	m.loading = true
	m.runner = tuikit.NewRunner().SetSize(m.contentSize())
	title, action := "Installing the Move controller", "bitwig-move-install"
	if route == "native" {
		title, action = "Installing the native controller", "bitwig-move-native-install"
	}
	var cmd tea.Cmd
	m.runner, cmd = m.runner.Start(title, actionsBin(), action)
	return m, cmd
}

func (m model) handleBitwigChoice(v string) (tea.Model, tea.Cmd) {
	switch v {
	case "guide":
		m.bitwigTipRoute = "schwung"
		m.push(scrBitwigGuide)
		return m, m.enterCmd()
	case "install":
		return m.requestBitwigInstall("schwung")
	case "uninstall":
		m.push(scrBitwigUninstallConfirm)
		return m, m.enterCmd()
	case "uninstall_module":
		m.push(scrBitwigModuleUninstallConfirm)
		return m, m.enterCmd()
	}
	return m, nil
}

func (m model) handlePresetConvertDone(done tuikit.RunnerDoneMsg) (tea.Model, tea.Cmd) {
	if done.Err != nil {
		return m, nil // stay on the log; esc/enter leave
	}
	m.presetOutputs = presetOutputPaths(m.runner.Output())
	if len(m.presetOutputs) == 0 && m.presetDir != "" {
		m.presetOutputs = []string{m.presetDir}
	}
	msg := "preset converted"
	if m.presetDir != "" {
		msg += " → " + m.presetDir
	}
	m.presetFiles = nil
	m.nav = []screen{scrMain}
	m.toast, _ = m.toast.SetOK(msg)
	if m.status.Connected {
		m.push(scrPresetUploadConfirm)
	} else {
		m.push(scrPresetNoMove)
	}
	return m, m.enterCmd()
}
