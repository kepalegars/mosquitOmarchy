# mixbay-reverse — USB reverse engineering harness

Real harness to capture, diff, label and replay the USB traffic
of an audio card. It does not guess anything: it captures what the vendor (or the
firmware) sends, then replays **only the observed bytes**.

## Why usbmon

`usbmon` is the Linux kernel's USB monitor. It sees control, bulk and
interrupt transfers, including when the card has been passed through to a Windows VM: this is
the method used by `douze` for the SSL 12 and by `open-apollo` for
the Apollo USB.

The harness reads the text API (`/sys/kernel/debug/usb/usbmon/<bus>u`): it gives
the full setup packet and the data, without depending on `tshark`/`tcpdump`.
Capture requires root; replay uses `pyusb` and udev permissions.

## Installation

```bash
./setup-mosquitomixbay.sh -y
```

The binary is deployed to `~/.local/bin/mixbay-reverse`.

Dependencies:

- Python 3.10+;
- `pyusb` for replay (`python-pyusb` / `python3-usb`);
- `usbmon` (kernel module) for capture;
- debugfs mounted (the script tries `modprobe usbmon` and `mount -t debugfs`).

## Guided flow

```bash
mixbay-reverse list
mixbay-reverse capture --guided --name "PreSonus Quantum ES 4" --match "Quantum ES"
```

1. **Channel discovery** (read-only): ALSA/PipeWire card, active
   profile, number of playback/capture channels, sinks and sources.
2. **Then one step per control**: `gain:input1`, `mute:input1`,
   `volume:output1`, etc. Each step captures a silent baseline, then
   **a single** action. You can skip (`s`) or stop (`q`).
3. **Diff**: new transfers or changed payload; identical polling
   is ignored.
4. **Save** to `~/.config/mosquitomixbay/reverse/<card>/<timestamp>/`.
5. **Final summary**, then back to Mixbay (replay, for its part, asks for `REPLAY`).

The guided steps never exceed the card's caps: Mixbay passes `--caps`, and a
standalone capture without `--caps` keeps the full gain/mute/volume walk.
The `--vid`/`--pid` flags select the USB device exactly, even when the ALSA
name is not part of the USB product name.

After the captures, draft the card through the Go schema validator:

```bash
mixbay-reverse propose --dir ~/.config/mosquitomixbay/reverse/<card>
mixbay-reverse propose --out /tmp/card.json
```

It fills the roles, caps, channel counts and USB IDs from the captures; the
USB bindings and the promotion to native stay manual.

The non-guided mode remains available to capture a single control:

```bash
mixbay-reverse capture --name "…" --label gain:input1
```

If the vendor application only exists for Windows, run it in a
Windows VM with USB passthrough. The host still sees the traffic via usbmon.

## Replay

```bash
mixbay-reverse show gain:input1
mixbay-reverse replay --label gain:input1 --dry-run
mixbay-reverse replay --label gain:input1 --yes
mixbay-reverse replay --label gain:input1 --verify
```

- Replay replays the window between the first and the last candidate
  transfer, **in the captured order**, including the intermediate GET/acks
  (essential for read-modify-write sequences).
- `--dry-run` shows everything without sending.
- Without `--yes`, you must type `REPLAY`.
- `--verify` compares IN reads against the captured values.
- `--detach` detaches the kernel driver for bulk/interrupt endpoints;
  use it only when necessary.

**Safety:** turn monitors down before any replay. A captured sequence
is real, but it may correspond to a dangerous action if you captured
something other than the intended control.

## What the harness does / does not do

Does:

- card resolution by name, VID:PID, bus/dev;
- usbmon text capture filtered by bus + devnum;
- submission/callback merge by URB ID;
- baseline/action diff (new transfer, changed payload);
- JSONL storage + readable capture + label map;
- control/bulk/interrupt replay, dry-run, confirmation, IN verification.

Does not do (yet):

- multi-byte HID capture with fragmented report reconstruction;
- replay of sequences that require very precise timing (the harness
  preserves order and a max 50 ms delay, not the exact timestamp);
- automatic control detection from the diff (the user labels it);
- automatic promotion of a beta card to native (the `Spec` mapping remains
  manual, after validation);
- support for Thunderbolt cards (usbmon does not see PCIe).

## Tests

```bash
python3 -m unittest discover -s harness/tests -v
```

The tests cover usbmon parsing (control IN/OUT, bulk OUT, interrupt IN),
the diff, the replay window and storage. No hardware required.

## TUI integration

- **Settings → Add an audio interface**: after the beta card is added, the
  guided harness starts on its own with the controls that card declares.
- On a beta card: **Restart reverse engineering** relaunches the harness.
- There is no separate "harness" entry in Settings.
- After the capture, the TUI shows a toast; `mixbay-reverse sessions` lists
  the labels.

The harness runs in the terminal via `tea.ExecProcess`, so the sudo prompts
and the guided questions remain usable.
