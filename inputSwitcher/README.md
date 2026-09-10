# Layout Switcher

Retypes text that was typed in the wrong keyboard layout — `Ghbdit` → `Привіт`
and back — using the layouts actually installed on this Mac, including the
custom [ЇЫЯ](../README.md) layout.

Two pieces:

| File | What it does |
|---|---|
| `src/generate_map.swift` | Asks macOS what every physical key produces in each layout and caches the answer in `~/.cache/layout_mappings.json`. Run once at install, and again after changing a layout. |
| `src/convert_layout.py` | Reads text on stdin, converts it, writes it to stdout. This is what a hotkey calls. |
| `src/agent/LayoutSwitcherAgent.swift` | Background agent that owns the global hotkey and converts the selection in place. This is what the hotkey runs. |
| `src/install_hotkey.py` | Alternative: a Services menu Quick Action instead of the agent. Only works in apps that honour Services text replacement. |
| `src/switch_selection.sh` | The same copy/convert/paste flow as a shell script, for testing or for binding from another launcher. |

The map is built from your real layouts, so nothing is hardcoded: swap ЇЫЯ for
ЙЦУКЕН and re-run the generator and everything still works.

## Install

### 1. Prerequisites

- **Xcode Command Line Tools** — provides `swiftc` and `/usr/bin/python3`:

  ```sh
  xcode-select --install
  ```

- **Both keyboard layouts added** in **System Settings → Keyboard → Input
  Sources**: a Latin one (ABC or U.S.) and the Cyrillic one (ЇЫЯ — see the
  [main README](../README.md) for installing it). The generator reads them from
  there; neither has to be the active layout.

### 2. Get the files

```sh
git clone git@github.com:kolodii-dmytro/universal_cyr_keylayout.git
cd universal_cyr_keylayout/inputSwitcher
```

### 3. Install the converter

```sh
./install.sh
```

This compiles the map generator, installs three commands into `~/.local/bin`,
builds the key map from your layouts and self-checks it:

```
~/.local/bin/layout-genmap            builds ~/.cache/layout_mappings.json
~/.local/bin/layout-switch            the converter itself
~/.local/bin/layout-switch-selection  copy → convert → paste, as a script
```

It should end with a line like `selftest: ok (174 eng->cyr …)`. If it says
`could not detect both layouts`, run `layout-genmap --list` and pin the right
ones — see [Troubleshooting](#troubleshooting).

Install somewhere else with `PREFIX=/usr/local ./install.sh`.

### 4. Install the hotkey

```sh
./install_agent.sh
```

This builds `~/Applications/LayoutSwitcher.app` — a background agent with no
Dock icon — registers it as a login item, starts it, and binds **⌘⌥Space**.

macOS assigns ⌘⌥Space to Spotlight's Finder search window, and system shortcuts
win over app ones, so free it first (once):

```sh
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 65 \
  '<dict><key>enabled</key><false/><key>value</key><dict><key>parameters</key>\
   <array><integer>32</integer><integer>49</integer><integer>1572864</integer></array>\
   <key>type</key><string>standard</string></dict></dict>'
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
```

Set `enabled` back to `<true/>` to give Spotlight its shortcut back. To use a
different key instead, see [Changing the hotkey](#changing-the-hotkey).

### 5. Grant Accessibility permission

The agent types ⌘C and ⌘V for you, which macOS gates. Approve **LayoutSwitcher**
in **System Settings → Privacy & Security → Accessibility**; it asks on first
run. The agent picks the grant up immediately — no restart, no logout.

Confirm it went through — the log should *not* mention permission:

```sh
tail -3 ~/Library/Logs/layout-switcher.log
```

### 6. Check it works

From the shell:

```sh
echo "Ghbdit, ,hfns!" | ~/.local/bin/layout-switch     # → Гчбдит, ,чфнс!
echo "Привіт, Ґрунт"  | ~/.local/bin/layout-switch     # → Privit, Grunt
~/.local/bin/layout-switch --selftest
```

Then for real: type something in the wrong layout in any app, select it, and
press **⌘⌥Space**. Every press is logged with the app it happened in:

```sh
tail -f ~/Library/Logs/layout-switcher.log
# 2026-09-10T16:08:44Z [Google Chrome] converted 10 chars: ntcn ntcn -> тест тест
```

### Uninstall

```sh
./install_agent.sh --uninstall     # agent, login item, app bundle
./install.sh --uninstall           # commands in ~/.local/bin and the cached map
```

Its entry under **Privacy & Security → Accessibility** can then be removed by
hand, and the Spotlight shortcut restored as shown in step 4.

## Changing the hotkey

When you press it, the agent copies the selection, converts it, pastes the
result back and restores your previous clipboard. To bind it elsewhere:

```sh
./install_agent.sh --key l --mods ctrl,opt,cmd
./install_agent.sh --key space --mods cmd,opt
./install_agent.sh --uninstall
```

`--mods` takes any of `ctrl`, `opt`, `cmd`, `shift`, comma separated. `--key`
takes a letter, one of `space`, `return`, `tab`, `esc`, or a decimal virtual key
code. Changing the hotkey does not rebuild the app, so the Accessibility grant
survives; editing the agent's source does rebuild it, and then macOS asks again.

Check the shortcut you pick is not already a macOS one, in **System Settings →
Keyboard → Keyboard Shortcuts**. The agent logs `could not register the hotkey`
when another app owns it, but a system shortcut silently wins instead.

Why an agent rather than a Services Quick Action: a Quick Action only works in
apps that honour Services text replacement, which excludes terminals, most
Electron apps and some browsers. The agent works everywhere, at the cost of the
Accessibility grant. `src/install_hotkey.py` still installs the Quick Action
version if you prefer it (`--key '@^~l'`, `--uninstall`); it needs no permission,
but it is the flaky route.

## Everyday use

Select the mistyped text, press ⌘⌥Space. The direction is detected from the text
itself, so the same key works both ways.

## Command reference

```sh
layout-switch                      # stdin → stdout
layout-switch "ghbdtn"             # convert an argument
layout-switch --clipboard          # convert the clipboard in place
layout-switch --direction cyr2eng  # force a direction instead of guessing
layout-switch --selftest -v        # verify the installed map
layout-switch --map PATH           # use a different map

layout-genmap                      # rebuild ~/.cache/layout_mappings.json
layout-genmap --list               # show every selectable input source + ID
layout-genmap --lat com.apple.keylayout.ABC --cyr org.unknown.keylayout.ЇЫЯ
layout-genmap --out ./map.json     # write somewhere else
```

## The map

`layout-genmap` walks key codes 0–63 in four modifier states — plain, Shift,
Option and Option+Shift — asks both layouts what each one produces, and records
every pair that differs. Run `--list` first if detection picks the wrong layout,
then pin the right ones with `--lat`/`--cyr`. `--verbose` prints what the Option
layer produced.

### The Option layer

Letters that live on ЇЫЯ's Option layer are covered, so text typed with Option
chords while ABC was active converts too:

| you typed | ABC gives you | you meant |
|---|---|---|
| Option+w | `∑` | щ |
| Option+\ | `«` | є |
| Option+y | `¥` | ї |
| Option+i | `ˆ` | і |
| Option+g | `©` | ґ |
| Option+Shift+w | `„` | Щ |
| Option+Shift+\ | `»` | Є |
| Option+Shift+y | `Á` | Ї |

Some of ABC's Option keys are **dead keys** (Option+i, Option+e, Option+`),
which reach the text in two different shapes, both handled:

- On their own, when the next letter cannot take the accent: `pˆr'¥na` → `пір'їна`.
- Composed into the next letter: Option+` then `e` gives `è`, which stands for
  two Cyrillic letters, `ъ` + `е`, so `obèdinenie` → `объединение`.

### Two characters that cannot be told apart

ABC produces the same character for two different chords, so the map has to pick
one, and picks the commoner:

- **`ˆ` → і**, never `І`. ABC gives `ˆ` for both Option+i and Option+Shift+i.
- **`` ` `` → ь**, never `ъ`. The dead grave on its own is the same character as
  the plain `` ` `` key, which is ь. Type ъ before a vowel and the composed form
  (`è`, `ÿ`, …) resolves it correctly; before a consonant it is genuinely
  ambiguous.

Six letters — **є і ї щ ё ґ** — also have hand-written entries in the `ONE_WAY`
table at the top of `src/generate_map.swift`, which fix what they turn into in
the Cyrillic→Latin direction:

```swift
let ONE_WAY: [String: String] = [
    "є": "\\", "і": "i", "ї": "y", "щ": "w", "ё": "e", "ґ": "g",  // + uppercase
]
```

Everything on the Option layer is one-way: `∑` → `щ` converts, but `щ` converts
back to `w`, not `∑`, because that is the key you would actually press. The map
records both sets in `oneWayEngToCyr` / `oneWayCyrToEng`, and `--selftest`
checks the plain layer round-trips while the one-way entries do not.## After changing a layout

Re-run `layout-genmap` whenever you edit the `.keylayout` file, or add or remove
an input source. The agent re-reads the map when it changes, so there is nothing
else to restart — and because the mapping lives in the map rather than in the
agent, that costs no rebuild and no new Accessibility grant.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Error: could not detect both layouts` | `layout-genmap --list`, then pin with `--lat`/`--cyr`. |
| `No layout map found` | Run `layout-genmap`. |
| Hotkey does nothing | Check `~/Library/Logs/layout-switcher.log`. "Accessibility permission not granted" means the grant is missing; "could not register the hotkey" means another app owns those keys — pick others with `--key`/`--mods`. |
| Beep, nothing converted | Nothing was selected, or the app did not respond to ⌘C in 0.6s. |
| Clipboard keeps the converted text | Intended for one paste only; the previous clipboard returns after ~0.4s. Pass `--keep-clipboard` to the agent to keep the converted text instead. |
| Agent not running after login | `launchctl print gui/$UID/com.local.layoutswitcher`; re-run `./install_agent.sh`. |
| Wrong direction chosen | The agent detects the direction per selection; force it by converting from the CLI with `layout-switch --direction`. |
| An extra blank line appears | Already handled: the converter only adds a newline when writing to a terminal. |

`instructions.md` is the original specification this was built from.
