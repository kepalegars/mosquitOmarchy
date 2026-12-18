# APM — Wine prefix snapshots

Design for the wine prefix snapshot so a plugin install or uninstall can be
undone. The plugin quarantine (`~/.cache/audio-plugin-manager-quarantine`) only moves
the plugin binary; it does not cover the registry, `ProgramData`, shared DLLs or presets.
A prefix snapshot does.

The first slice (commit `6e305e7`) ships the mechanics: create, list, restore,
delete, busy check, free-space check, safe-member validation,
`<prefix>.before-restore-<time>`. It still archives the **whole** prefix, which
this document replaces. Review notes at the end.

## Why not one prefix per vendor

Separate prefixes cost several GB each and multiply Wine runtimes. One prefix
plus a cheap, filtered, compressed snapshot is the better trade.

## What a snapshot contains

Scope is chosen by the manifest, not by copying the prefix:

| Scope | Contents |
|---|---|
| `plugins` (default) | the APM-known payload only, see below |
| `full` | the whole prefix, the escape hatch when something foreign was installed |

`plugins` = the union of:

1. every path recorded in `audio-plugin-manager-state.json`:
   `plugins[].files[]` and `plugins[].standalones[]` (the bundle directories
   above them, not just the leaf file, so `Contents/x86_64-win` survives);
2. the plugin format roots (`VST_VST2`, `VST_VST3`, `VST_CLAP`) minus files APM
   never installed — the roots themselves are small once filtered;
3. every standalone app of the prefix: the folders of executable files under
   `Program Files` / `Program Files (x86)` that are not uninstallers, helpers,
   scanners or Wine's own apps (SubLabXL, Addictive Drums 2, KHS Hub, Mercurial
   Hub, …), plus whatever the state log records as a standalone;
4. user data: `drive_c/users/<u>/AppData/{Roaming,Local}`,
   `drive_c/users/<u>/Documents` (presets), always kept, ~26 MB here;
5. registry: `system.reg`, `user.reg`, `userdef.reg`;
6. `ProgramData` vendor directories whose name matches a plugin key or vendor.

Wine's own `windows/` (2.0 GB here) and built-in applications are never
included unless the scope is `full`.

The manifest is written before archiving and embedded in the archive, so the
snapshot is self-describing:

```json
{"schema":2,"kind":"prefix-backup","created":"2026-12-14T11:42:00+01:00",
 "prefix":"/home/u/.wine-vst","label":"before-install","scope":"plugins",
 "log":"snapshot.log",
 "entries":[{"path":"drive_c/Program Files/Common Files/VST3/X.vst3","bytes":1234}],
 "selected_bytes":1234,"prefix_bytes":987654,"excluded_bytes":986420}
```

## Compression and size

`tar -I 'zstd -<level> --long=27 -T0'`, level from a preference:

| Setting | Command | Use |
|---|---|---|
| `fastest` (default) | `zstd -3` | quick, ~3x |
| `smallest` | `zstd -10 --long=27` | most of the ratio, reasonable CPU |

Measured on this machine (16 threads, `-T0`; plugins = 4.47 GB payload,
full = 9.96 GB prefix):

| Scope | Level | Archive | Wall | CPU |
|---|---|---|---|---|
| plugins | fastest | 2.39 GB | 13 s | 44 s |
| plugins | smallest | 2.08 GB | 41 s | 225 s |
| full | fastest | 5.29 GB | 20 s | 112 s |
| full | smallest | 4.65 GB | 1m28 | 8m39 |

`zstd -19` was dropped: it bought ~6% over `smallest` for ~12x the CPU.

Guards, all logged:

- if the chosen payload exceeds `BACKUP_WARN_GB` (default 8 GB), the create step
  asks for confirmation and shows the five biggest entries first;
- an entry bigger than 2 GB without a plugin reference is excluded even in
  `full`'s manifest note (never silently dropped from the archive in `full`);
- free space must cover the payload size before writing.

## Retention

After a successful create:

- keep the newest `BACKUP_KEEP` snapshots per prefix (preference, default 3, 1–10);
- also drop the globally oldest while the folder exceeds `BACKUP_CAP_GB` (default 20);
- never delete the snapshot just written, and never delete one that is being
  restored;
- the create log and the list screen both name what was pruned.

## Restore

1. Refuse if a DAW or a `yabridge-host` holds the prefix (`apm_prefix_blocked`).
2. Read the manifest; refuse a `schema` newer than this APM.
3. Validate every member: relative, no `..`, under the recorded prefix.
4. Extract to a temp dir next to the prefix.
5. For each manifest entry, move the current path aside to
   `<path>.before-restore-<time>` (bounded: entries, not the whole prefix), then
   move the snapshot's copy in.
6. Report the moved-aside paths so the user can roll that back too.

A `full` restore keeps today's behaviour: rename the whole prefix aside to
`<prefix>.before-restore-<time>` beside it, put the extracted tree back. Those
whole-prefix copies are not pruned automatically — remove old ones by hand once the
restore is confirmed.

## The snapshot log

`prefix-backup-log <archive>` reads the sidecar manifest (older snapshots fall
back to the embedded `manifest.json`, then to `snapshot.log`). Header bullets,
then the Windows plugin list written the way the installed-plugins page reads
when every vendor is expanded, then the native plugins, standalone apps and the
rest of what the snapshot keeps. No per-entry sizes: the only number is the
compressed archive size.

```
# Wine prefix snapshot — wine-vst

- Created: 2026-12-15 12:44
- Scope: the plugins and user data
- Entries: 172
- Compressed: 2.2 GB

### Airwindows (with BaconPaul and members of the Surge Synth Team)
- Airwindows Consolidated [v3 clap]
### FabFilter
- FabFilter Pro-Q 4 [v2 v3 clap]
...
- Dagon [v3]
- Keyscape [v2 v3]

## Native plugins
- Orbinator [v3 lv2]
...

## Standalone apps
- Airwindows Consolidated
- FAW/SubLabXL
- Mercurial Tones Hub
...

## Presets and user data
- Arturia
...
- kapeq_mosquito/AppData/Roaming
...

## Licences
- PACE Anti-Piracy
- iLok

## Registry
- system.reg
...
```

`Entries` is the number of distinct plugins (one entry per plugin even when it
is present in several formats). There is no `## Plugins` heading: the vendor
`###` groups follow the header bullets directly and are separated by no blank
line, and plugins with no vendor group come last with no `###` heading. Native
plugins are pulled out into `## Native plugins` in both scopes, placed just
before `## Standalone apps`. `##` sections are separated by a blank line.
`Compressed` is the last header bullet. `Standalone apps` is a flat list — no
subcategories. ProgramData plugin data is folded into `Presets and user data`
rather than getting a `Plugin data` heading; `Licences` lists the iLok / PACE
licence data and comes before `Registry`.

The plugin list is the same in both scopes: it is built at snapshot time by
scanning the prefix's VST2/VST3/CLAP roots and the host-native plugin folders,
with formats merged per plugin, and stored in the manifest, so the log never
opens the archive and never depends on the live prefix. A `full` snapshot shows
the same plugin list, native plugins and `Standalone apps` section, followed by
one short line stating that all presets and user data, licences and registry
present in the prefix are kept in the snapshot, along with every other entry it
contains. A `plugins` snapshot instead spells out the `Presets and user data`,
`Licences`, `Registry` and `Other files in the prefix` sections. Snapshots
taken before the plugin inventory existed show no plugin section.

`snapshot.log` stays in every archive for tools, but the screen no longer shows
raw byte counts or raw `drive_c/...` paths. The TUI shows the list in the
existing log viewer (`scrInfo`).

## Where it lives

- Data: `~/.local/state/audio-plugin-manager/prefix-backups/`, folder 0700,
  archive and sidecar 0600.
- Sidecar `<name>.json`: the manifest plus `archive`, `bytes`, `source_bytes`,
  so the list screen never opens an archive.
- Actions: `prefix-backup-list`, `prefix-backup-create <prefix> <label> [scope]`,
  `prefix-backup-restore <archive>`, `prefix-backup-delete <archive>` (moves
  the snapshot to the quarantine; `prefix_backup_quarantine`),
  `prefix-backup-log <archive>` (grouped list rendered from the manifest).

## Menu placement

Windows VST Plugins (Wine), after "Open prefix folder":

```
Snapshot the wine prefix now
Wine prefix snapshots
```

No ellipsis on the second row: it opens the list, it does not ask a question.
Not shown anywhere else. No row when the prefix has no `drive_c` (nothing to
back up), and the list row is dimmed when the folder is empty instead of opening
an empty screen.

Snapshots are taken on demand, plus one automatic snapshot before each Windows
plugin install when that setting is on (below); nothing else runs on its own.

The same state-log filter applies to the rest of this menu: "redundant wine
drive letters", "empty wine prefix temp folders", "manage prefixes" move targets
and the prefix pickers only look at prefixes the state log names.

- **Snapshot the wine prefix now**: only the prefixes named in the state log are
  offered (usually just `~/.wine-vst`; prefixes found on disk for unrelated
  apps — `~/.wine-guitarpro8`, a wires `environment` — are not). With a single
  prefix in the log the picker is skipped entirely; otherwise it is shown. Then
  a label prompt (`before-<plugin>`, free text, empty = date only), then a
  confirmation that states scope, entry count, estimated size and compression,
  then the streamed run and its log. The confirmation doubles as the size
  guard: the run forces past the 8 GB warning, since the size was just shown.
- **Wine prefix snapshots…**: list, newest first, one row per snapshot:
  `2026-12-14 11:42 · before-install · plugins · 4.1 GB · 12 entries`.
  Keys: `Enter` log, `r` restore (confirm, then stream, then log), `d` delete
  (confirm; the archive and sidecar move to
  `~/.cache/audio-plugin-manager-quarantine/<time>-prefix-snapshot.XXXXXX`,
  nothing is destroyed — "Empty the quarantine" in Settings deletes them and
  says how many prefix snapshots it holds), `Esc` back. Deleting the last snapshot returns to the Wine menu. No checkbox/multi-select: deleting several snapshots at
  once is not worth the state. Retention pruning (`BACKUP_KEEP`/cap) still
  removes old snapshots permanently and never quarantines them.
- Per-plugin detail popup: no snapshot row in this slice. Snapshotting a single
  plugin is what quarantine already does.

Preferences live in Settings, under their own section (the Settings screen is
grouped: General (which also holds "Empty the quarantine"), Plugin windows,
Fixes, Plugin library, Prefix snapshots):

```
Prefix snapshots
  Keep the last: 3 snapshots                    (←/→ or Enter: 1, 2, 3, 5, 10)
  Compression: fastest                          (←/→ or Enter: fastest, smallest)
  What to back up: the plugins and user data  (←/→ or Enter: plugins / full)
  Snapshot before each install: On              (←/→ or Enter: On / Off)
  Snapshot before each uninstall: Off           (←/→ or Enter: On / Off)
```

Every Settings/Wine-menu row whose value can change responds to `←`/`→` as
well as `Enter` (the row label carries the value, never a trailing ellipsis).
The new value shows at once; it is written after a short dwell, so holding an
arrow does not spawn one write per keystroke.

`r` puts the highlighted row back to its default (`File picker: Default`,
`Wine runtime: ableton`, `Keep the last: 3 snapshots`, `Compression: fastest`,
`What to back up: the plugins and user data`, …). `R` resets every value row
on the page, after a confirmation, and both show a toast naming what was reset.
The help bar only lists `r` while the cursor is on a resettable row; `R` is
always listed on these two pages.

Persisted as `BACKUP_KEEP` / `BACKUP_COMPRESSION` /
`BACKUP_BEFORE_INSTALL` / `BACKUP_BEFORE_UNINSTALL` in the shared `prefs`
file, and reported by `status-json` (`backup_keep`, `backup_compression`,
`backup_scope`, `backup_before_install`, `backup_before_uninstall`, plus
`state_prefixes`), set by `set-backup-keep <n>` /
`set-backup-compression <level>` / `set-backup-scope plugins|full` /
`set-backup-before-install yes|no` / `set-backup-before-uninstall yes|no`.
`status-json` also reports
`prefix_backup_count` and `prefix_has_drive_c`, which gate the two menu rows;
the count is refreshed from the real list whenever the list screen loads.

### Snapshot before each install or uninstall

When `Snapshot before each install` is on (default), `install_plugin` takes a
snapshot labelled `before-install` right before it runs a Windows installer —
the same step that goes through yabridge. Native plugins never reach that
function, so they are never snapshotted. A failed snapshot (prefix busy, no
space, zstd missing) logs a warning and the install continues; the scope,
compression and keep-N rules are the same as a manual snapshot.

When `Snapshot before each uninstall` is on (default off),
`uninstall_target` takes a snapshot right before it runs the vendor
uninstaller, with the plugin name in the label and archive filename
(`before-uninstall-<plugin>`). A multi-plugin batch takes one snapshot per
prefix, before its first plugin; later batches take a new one. A failed
snapshot warns and the uninstall continues.

## Remaining work

1. Done: `prefix_backup_manifest` (scope → entry list, sizes) and the archive
   built from it.
2. Done: compression + retention + size guards in `prefix_backup_create`.
3. Done: manifest-aware restore; the `full` path is kept.
4. Done: `prefix-backup-log` action, plus `prefix-backup-estimate`.
5. Done: the two menu rows, the list screen (`scrPrefixBackups`, `r` restore /
   `d` delete / `enter` log), the prefix picker and the label prompt.
6. Done: auto snapshot before each Windows install and uninstall (settings,
   plugin-named uninstall archive, one snapshot per batch, same retention).

## Review of the first slice

Kept as is: busy/lock check, free-space check, sidecar, 0600/0700, safe-member
validation against `..`/absolute paths, extraction to a temp dir, the
`<prefix>.before-restore-<time>` rule, delete restricted to the snapshot folder.

Changed by the plan: the archive source becomes the manifest instead of the whole
prefix (`plugins` default), compression level is explicit, retention and size
guards are added, restore becomes manifest-aware, and `snapshot.log` joins the
archive.

Fixed now in the slice: `prefix-backup-create` writes the archive path as the
only stdout line (progress goes to stderr), so the action can return JSON.

Known limits: no dedup or incremental snapshot — each one is a full payload;
a 6 GB plugin set costs 6 GB per kept snapshot, which is what retention bounds.
