// LayoutSwitcherAgent — a background agent that owns a global hotkey and
// converts the current selection in place: copy, convert, paste, restore.
//
// Works in every app, including terminals and Electron apps, because it does
// not rely on the macOS Services menu.  The cost is one Accessibility grant:
// synthesising Cmd+C / Cmd+V requires it.
//
//   LayoutSwitcher --key l --mods ctrl,opt,cmd
//
// Key names: a single letter, or a decimal virtual key code.
// Modifiers:  ctrl, opt (alt), cmd, shift — comma separated.

import Cocoa
import Carbon

// MARK: - The map

struct LayoutMap: Decodable {
    let engToCyr: [String: String]
    let cyrToEng: [String: String]
}

final class Converter {
    private var engToCyr: [String: String] = [:]
    private var cyrToEng: [String: String] = [:]
    private let path: String
    private var loadedStamp: Date?

    init(path: String) {
        self.path = path
        reload()
    }

    /// Re-read the cache when it changes, so `layout-genmap` takes effect
    /// without restarting the agent.
    func reload() {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        if let stamp = stamp, stamp == loadedStamp { return }
        loadedStamp = stamp
        guard let data = FileManager.default.contents(atPath: path),
              let map = try? JSONDecoder().decode(LayoutMap.self, from: data) else {
            log("could not read the map at \(path) — run layout-genmap")
            return
        }
        engToCyr = map.engToCyr
        cyrToEng = map.cyrToEng
        log("map loaded: \(engToCyr.count) eng->cyr, \(cyrToEng.count) cyr->eng")
    }

    private func score(_ text: String, _ table: [String: String]) -> Int {
        text.reduce(0) { $0 + (table[String($1)] != nil ? 1 : 0) }
    }

    func convert(_ text: String) -> String {
        reload()
        let table = score(text, cyrToEng) > score(text, engToCyr) ? cyrToEng : engToCyr
        return String(text.map { table[String($0)] ?? String($0) }.joined())
    }
}

func log(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(stamp) \(message)\n".data(using: .utf8)!)
}

// MARK: - Synthetic keystrokes

let eventSource = CGEventSource(stateID: .combinedSessionState)

func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
    guard let down = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false) else { return }
    down.flags = flags
    up.flags = flags
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
}

/// The user is still holding the hotkey's modifiers when it fires; posting
/// Cmd+C on top of a held Ctrl+Opt reaches the app as Ctrl+Opt+Cmd+C, which
/// does nothing.  Wait for the physical keys to come up.
@discardableResult
func waitForModifiersReleased(timeout: TimeInterval = 3.0) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    let watched: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    while Date() < deadline {
        if CGEventSource.flagsState(.combinedSessionState).intersection(watched).isEmpty { return true }
        usleep(5_000)
    }
    return false
}

/// Last resort when the modifiers are held down for longer than the wait:
/// tell the system those keys are up, so our Cmd+C is not contaminated.
func releaseModifierKeys() {
    for keyCode: CGKeyCode in [55, 56, 58, 59] {   // cmd, shift, opt, ctrl
        if let up = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false) {
            up.flags = []
            up.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - The conversion itself

let kVK_C: CGKeyCode = 8
let kVK_V: CGKeyCode = 9

func switchSelection(converter: Converter, restoreClipboard: Bool) {
    let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown app"

    guard AXIsProcessTrusted() else {
        log("[\(frontApp)] Accessibility permission missing — cannot send Cmd+C. "
            + "Approve LayoutSwitcher in System Settings > Privacy & Security > Accessibility.")
        NSSound.beep()
        return
    }

    if !waitForModifiersReleased() {
        log("[\(frontApp)] modifiers still held after 3s — forcing them up")
        releaseModifierKeys()
    }
    usleep(50_000)   // let the app process the key-ups before we type at it

    let pasteboard = NSPasteboard.general
    let saved = pasteboard.string(forType: .string)

    // Two attempts: some apps drop the first synthetic keystroke after the
    // hotkey's own keys come up.
    var selection: String?
    for attempt in 1...2 {
        let before = pasteboard.changeCount
        postKey(kVK_C, flags: .maskCommand)

        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            if pasteboard.changeCount != before {
                selection = pasteboard.string(forType: .string)
                break
            }
            usleep(10_000)
        }
        if selection != nil { break }
        if attempt == 1 { usleep(150_000) }
    }

    guard let text = selection, !text.isEmpty else {
        log("[\(frontApp)] no text copied — is anything selected, and does this app copy with Cmd+C?")
        NSSound.beep()
        if let saved = saved {
            pasteboard.clearContents()
            pasteboard.setString(saved, forType: .string)
        }
        return
    }

    let converted = converter.convert(text)
    pasteboard.clearContents()
    pasteboard.setString(converted, forType: .string)
    usleep(30_000)   // give the app a moment to see the new pasteboard contents
    postKey(kVK_V, flags: .maskCommand)
    log("[\(frontApp)] converted \(text.count) chars: \(text.prefix(20)) -> \(converted.prefix(20))")

    guard restoreClipboard, let saved = saved else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        pasteboard.clearContents()
        pasteboard.setString(saved, forType: .string)
    }
}

// MARK: - Arguments

func argValue(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let letterCodes: [Character: UInt32] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32,
    "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, " ": 49,
]

let keyArg = (argValue("--key") ?? "l").lowercased()
guard let keyCode = UInt32(keyArg) ?? keyArg.first.flatMap({ letterCodes[$0] }) else {
    log("unknown --key \(keyArg)")
    exit(1)
}

var modifiers: UInt32 = 0
for name in (argValue("--mods") ?? "ctrl,opt,cmd").split(separator: ",") {
    switch name.trimmingCharacters(in: .whitespaces) {
    case "ctrl", "control": modifiers |= UInt32(controlKey)
    case "opt", "alt", "option": modifiers |= UInt32(optionKey)
    case "cmd", "command": modifiers |= UInt32(cmdKey)
    case "shift": modifiers |= UInt32(shiftKey)
    default: log("unknown modifier \(name)"); exit(1)
    }
}

let mapPath = argValue("--map")
    ?? NSString(string: "~/.cache/layout_mappings.json").expandingTildeInPath
let restoreClipboard = !CommandLine.arguments.contains("--keep-clipboard")
let converter = Converter(path: mapPath)

// MARK: - Accessibility

let trusted = AXIsProcessTrustedWithOptions(
    [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
)
if !trusted {
    log("Accessibility permission not granted yet — approve LayoutSwitcher in")
    log("System Settings > Privacy & Security > Accessibility, then it works immediately.")
}

// MARK: - Hotkey

var hotKeyRef: EventHotKeyRef?
let hotKeyID = EventHotKeyID(signature: OSType(0x4C535743 as UInt32), id: 1)  // 'LSWC'

let workQueue = DispatchQueue(label: "com.local.layoutswitcher.work")

let handler: EventHandlerUPP = { _, _, _ in
    workQueue.async {
        switchSelection(converter: converter, restoreClipboard: restoreClipboard)
    }
    return noErr
}

var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                              eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, nil, nil)

let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
if status != noErr {
    log("could not register the hotkey (error \(status)) — another app probably owns it")
    exit(1)
}
log("hotkey registered (key code \(keyCode), modifier mask \(modifiers)); waiting")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar
app.run()
