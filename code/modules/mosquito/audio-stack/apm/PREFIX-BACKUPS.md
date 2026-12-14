# APM — Wine prefix backups

Design for "back up the wine prefix" so a plugin install or uninstall can be
undone. The plugin quarantine (`~/.cache/vst-quarantine`) only moves the plugin
binary; it does not cover the registry, `ProgramData`, shared DLLs or presets.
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
3. user data: `drive_c/users/<u>/AppData/{Roaming,Local}`,
   `drive_c/users/<u>/Documents` (presets), always kept, ~26 MB here;
4. registry: `system.reg`, `user.reg`, `userdef.reg`;
5. `ProgramData` vendor directories whose name matches a plugin key or vendor.

Everything else under `Program Files` and `ProgramData` is skipped: Wine's own
`windows/` (2.0 GB here) is never included, and an unrelated app installed in
the prefix stays out unless the scope is `full`.

The manifest is written before archiving and embedded in the archive, so the
snapshot is self-describing:

```json
{"schema":2,"kind":"prefix-backup","created":"2026-12-14T11:42:00+01:00",
 "prefix":"/home/u/.wine-vst","label":"before-install","scope":"plugins",
 "log":"snapshot.log",
 "excluded":[{"path":".../Program Files/Foo","reason":"no plugin reference","bytes":1234}],
 "entries":[{"path":"drive_c/Program Files/Common Files/VST3/X.vst3","plugin":"X","bytes":1234}]}
```

## Compression and size

`tar -I 'zstd -<level> --long=27 -T0'`, level from a preference:

| Setting | Command | Use |
|---|---|---|
| `fast` | `zstd -3` | quick, ~3x |
| `balanced` (default) | `zstd -10 --long=27` | most of the ratio, reasonable CPU |
| `max` | `zstd -19 --long=27` | archive you intend to keep |

Guards, all logged:

- if the chosen payload exceeds `BACKUP_WARN_GB` (default 8 GB), the create step
  asks for confirmation and shows the five biggest entries first;
- an entry bigger than 2 GB without a plugin reference is excluded even in
  `full`'s manifest note (never silently dropped from the archive in `full`);
- free space must cover the payload size before writing.

## Retention

After a successful create:

- keep the newest `BACKUP_KEEP` snapshots (preference, default 3, 1–10);
- also drop the oldest while the folder exceeds `BACKUP_CAP_GB` (default 20);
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

A `full` restore keeps today's behaviour: rename the whole prefix aside, put the
extracted tree back.

## The snapshot log

Every archive carries `snapshot.log`: the manifest summary (what was included,
excluded and why, sizes, compression level, duration) plus, for a snapshot taken
around an install/uninstall, the captured installer output. It is read without
extracting the archive:

```
tar --zstd -xOf <archive> snapshot.log
```

The TUI shows it in the existing log viewer (`scrInfo`).

## Where it lives

- Data: `~/.local/state/audio-plugin-manager/prefix-backups/`, folder 0700,
  archive and sidecar 0600.
- Sidecar `<name>.json`: the manifest plus `archive`, `bytes`, `source_bytes`,
  so the list screen never opens an archive.
- Actions: `prefix-backup-list`, `prefix-backup-create <prefix> <label> [scope]`,
  `prefix-backup-restore <archive>`, `prefix-backup-delete <archive>`,
  `prefix-backup-log <archive>` (prints `snapshot.log`).

## Menu placement

Windows VST Plugins (Wine), after "Open prefix folder":

```
Back up the wine prefix now
Wine prefix backups
```

No ellipsis on the second row: it opens the list, it does not ask a question.
Not shown anywhere else. No row when the prefix has no `drive_c` (nothing to
back up), and the list row is dimmed when the folder is empty instead of opening
an empty screen.

- **Back up the wine prefix now**: prefix picker if several prefixes are known
  (default first), then a label prompt (`before-<plugin>`, free text, empty =
  date only), then a confirmation that states scope, entry count, estimated
  size and compression, then the streamed run and its log.
- **Wine prefix backups…**: list, newest first, one row per snapshot:
  `2026-12-14 11:42 · before-install · plugins · 4.1 GB · 12 entries`.
  Keys: `Enter` log, `R` restore (confirm, then stream, then log), `D` delete
  (confirm), `Esc` back. No checkbox/multi-select: deleting several snapshots at
  once is not worth the state.
- Per-plugin detail popup: no snapshot row in this slice. Snapshotting a single
  plugin is what quarantine already does.

Preferences live in Settings, under their own section (the Settings screen is now
grouped: General, Plugin windows, Install fixes, Plugin library, Prefix backups,
Maintenance):

```
Prefix backups
  Keep the last 3 snapshot(s)        (Enter cycles 1, 2, 3, 5, 10)
  Compression: balanced              (Enter cycles fast, balanced, max)
```

Persisted as `BACKUP_KEEP` / `BACKUP_COMPRESSION` in the shared `prefs` file, and
reported by `status-json` (`backup_keep`, `backup_compression`), set by
`set-backup-keep <n>` / `set-backup-compression <level>`.

## Remaining work

1. `prefix_backup_manifest` (scope → entry list, exclusions, sizes) and the
   archive built from it.
2. Compression + retention + size guards in `prefix_backup_create`.
3. Manifest-aware restore; keep the `full` path.
4. `prefix-backup-log` action.
5. TUI: the two menu rows, the list screen (`scrPrefixBackups`), the label
   prompt. Done: the two preference rows in the new Settings section.
6. Auto snapshot before install/uninstall (separate TODO item) reuses
   `prefix_backup_manifest` and the same retention.

## Review of the first slice

Kept as is: busy/lock check, free-space check, sidecar, 0600/0700, safe-member
validation against `..`/absolute paths, extraction to a temp dir, the
`<prefix>.before-restore-<time>` rule, delete restricted to the backup folder.

Changed by the plan: the archive source becomes the manifest instead of the whole
prefix (`plugins` default), compression level is explicit, retention and size
guards are added, restore becomes manifest-aware, and `snapshot.log` joins the
archive.

Fixed now in the slice: `prefix-backup-create` writes the archive path as the
only stdout line (progress goes to stderr), so the action can return JSON.

Known limits: no dedup or incremental backup — each snapshot is a full payload;
a 6 GB plugin set costs 6 GB per kept snapshot, which is what retention bounds.
