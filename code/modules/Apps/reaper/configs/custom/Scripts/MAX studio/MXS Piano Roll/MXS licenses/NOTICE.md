# MXS license notices

MXS scripts by Max.Studio. Every file is under the MIT license ([MIT.txt](MIT.txt)), except where this notice says otherwise.

## MXS Browser: GNU GPL version 3

`MXS Browser.lua` is distributed under GNU GPL version 3 only ([GPL-3.0.txt](GPL-3.0.txt)). Its unified search for FX, chains and track templates was inspired by [Quick Adder 2](https://github.com/Neutronic/ReaScripts/blob/master/Utilities/Quick%20Adder%202/neutronic_Quick%20Adder%202.lua) by Neutronic, licensed under GNU GPL version 3. A comparison with the Quick Adder 2 source found no substantive identical code lines, but it cannot rule out adapted code, so the Browser keeps the attribution and the same license.

The MIT files the Browser uses (`MXS UI.lua`, `MXS Keys.lua`, `MXS Browser - Search.lua`) and the MIT portions inside it (below) may be used in a GPL program, so the Browser as a whole is distributed under GPL version 3.

## Code by Ilias-Timon Poulakis (FeedTheCat), MIT

These portions keep the MIT license and copyright notice of their originals ([FeedTheCat - MIT.txt](FeedTheCat%20-%20MIT.txt)), from [Reaper-Tools](https://github.com/iliaspoulakis/Reaper-Tools):

- `MXS Browser.lua`: the pitch detection, the pitch-name parsing and the tuner behavior, adapted from MX Tuner. The notice is also embedded in the script.
- `MXS Piano Roll.lua`: the chord detection and chord name table, ported from Lil Chordbox; the adaptive grid, after Adaptive grid.
- `MXS Audio Editor/timeline.lua`: the adaptive grid, after Adaptive grid.

## reaper_60hz, MIT

`UserPlugins/reaper_60hz` (.so, .dll, .dylib) is a small REAPER extension by Max.Studio under the MIT license ([MIT.txt](MIT.txt)). It makes REAPER's UI timer tick faster (the same idea as cfillion's "reaper_60fps" gist, written from scratch) and, on Linux, paces REAPER's main loop and copies only the changed parts of a window to the screen. It is in every MXS package except MXS Startup Actions, with its source and build script in `Source/reaper_60hz/`.

## Compatibility

No GPL code is in MXS Chain, MXS Piano Roll, MXS Audio Editor, MXS Startup Actions or the files they share, so each of them is MIT as a whole. MIT code may be included in a GPL program, which is what the Browser does. The Suite Bundle is a collection of these programs: each file keeps its own license.
