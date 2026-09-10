# ЇЫЯ Keyboard Layout

Custom macOS keyboard layout generated with the Ukelele app.

## Install
- Download or clone this repository.
- Copy the file `ЇЫЯ.keylayout` (and optional `ЇЫЯ.icns` icon) to `~/Library/"Keyboard Layouts"/`.
- Sign out of macOS and sign back in, or restart, so the layout appears in `System Settings → Keyboard → Input Sources`.
- Add the layout from `Input Sources` and select it from the menu bar when you want to use it.

## Convert text typed in the wrong layout

`inputSwitcher/` holds a hotkey tool for this layout: select text that came out
as `Ghbdit` because the wrong input source was active, press **⌘⌥Space**, and it
becomes `Привіт` in place — in any app, in both directions, Option-layer letters
(`pi∑alka` → `пищалка`) included.

See [inputSwitcher/README.md](inputSwitcher/README.md) for installation.
