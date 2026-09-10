// generate_map.swift — builds the Latin <-> Cyrillic key map used by
// convert_layout.py and the hotkey agent, by asking macOS what each physical
// key produces in each of your installed keyboard layouts.
//
// It sweeps four modifier states — plain, Shift, Option and Option+Shift — so
// letters that live on the Option layer are covered too.  Option keys that are
// *dead* in the Latin layout (Option+i, Option+`, Option+e ...) are handled as
// well, in both the forms they can reach the text:
//
//   ˆ   the accent on its own, when the next letter cannot take it  ->  і
//   è   the accent composed into the next letter                    ->  ъе
//
// Run it once at install time, and again whenever you add, remove or edit a
// keyboard layout.
//
// Usage:
//   layout-genmap                       write ~/.cache/layout_mappings.json
//   layout-genmap --list                list selectable input sources and exit
//   layout-genmap --lat ID --cyr ID     pin the layouts instead of guessing
//   layout-genmap --out PATH            write somewhere else
//   layout-genmap --verbose             show what the Option layer produced
//
// From a source checkout, without installing:
//   swift src/generate_map.swift --list

import Foundation
import Carbon

struct LayoutMap: Codable {
    var engToCyr: [String: String]
    var cyrToEng: [String: String]
    /// Characters in `cyrToEng` that have no matching `engToCyr` entry, so a
    /// round-trip through them is intentionally lossy.  See ONE_WAY below.
    var oneWayCyrToEng: [String]
    /// Latin characters in `engToCyr` that do not come back: the Option-layer
    /// ones, whose Cyrillic letters are reached from a plain key instead.
    var oneWayEngToCyr: [String]
}

// MARK: - One-way overrides
//
// These Cyrillic letters live on the Option layer of the ЇЫЯ layout, so a plain
// keyCode x Shift sweep can never reach them.  They are added to cyrToEng only:
// the reverse slots are already taken by the base-layer letters (i->и, y->ы,
// w->ш, e->е, g->г, \->э), and pressing a bare Latin key can never have been
// meant as an Option-layer character.
//
// Uppercase forms follow the same key: Є pairs with "|" because | is Shift+\,
// matching the sweep's own \->э / |->Э pairing.  Edit freely.
let ONE_WAY: [String: String] = [
    "є": "\\", "Є": "|",
    "і": "i",  "І": "I",
    "ї": "y",  "Ї": "Y",
    "щ": "w",  "Щ": "W",
    "ё": "e",  "Ё": "E",
    "ґ": "g",  "Ґ": "G",   // note: the layout puts ґ on Option+h; g is the phonetic pairing
]

// MARK: - CLI arguments

func argValue(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
let listOnly = CommandLine.arguments.contains("--list")
let verbose = CommandLine.arguments.contains("--verbose")
let latFilter = argValue("--lat")
let cyrFilter = argValue("--cyr")
let outPath = argValue("--out") ?? "~/.cache/layout_mappings.json"

// MARK: - Input sources

func selectableSources() -> [TISInputSource] {
    let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary
    guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
        return []
    }
    return sources.filter { source in
        guard let prop = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(prop).takeUnretainedValue())
    }
}

func stringProperty(_ source: TISInputSource, _ key: CFString!) -> String? {
    guard let prop = TISGetInputSourceProperty(source, key) else { return nil }
    return (Unmanaged<CFString>.fromOpaque(prop).takeUnretainedValue() as String)
}

func sourceID(_ source: TISInputSource) -> String { stringProperty(source, kTISPropertyInputSourceID) ?? "<no id>" }
func sourceName(_ source: TISInputSource) -> String { stringProperty(source, kTISPropertyLocalizedName) ?? "<no name>" }
func hasLayoutData(_ source: TISInputSource) -> Bool {
    TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) != nil
}

let sources = selectableSources()

if listOnly {
    print("Selectable keyboard input sources (\(sources.count)):\n")
    for s in sources {
        print("  \(hasLayoutData(s) ? "[map]" : "[   ]") \(sourceName(s))")
        print("        \(sourceID(s))")
    }
    print("\n[map] = exposes UCKeyboardLayout data and can be used by this script.")
    exit(0)
}

func pick(_ explicit: String?, fallback: (TISInputSource) -> Bool) -> TISInputSource? {
    if let explicit = explicit {
        return sources.first { sourceID($0) == explicit || sourceID($0).contains(explicit) }
    }
    return sources.first(where: fallback)
}

let latSource = pick(latFilter) { s in
    guard hasLayoutData(s) else { return false }
    let id = sourceID(s)
    return id.contains("US") || id.contains("ABC") || id.contains("ANSI")
}
let cyrSource = pick(cyrFilter) { s in
    guard hasLayoutData(s) else { return false }
    let id = sourceID(s)
    if id.contains("US") || id.contains("ABC") || id.contains("ANSI") { return false }
    return !id.contains("Japanese") && !id.contains("Chinese")
}

guard let lat = latSource, let cyr = cyrSource else {
    FileHandle.standardError.write("""
    Error: could not detect both layouts.
      latin:    \(latSource.map(sourceID) ?? "NOT FOUND")
      cyrillic: \(cyrSource.map(sourceID) ?? "NOT FOUND")
    Run with --list to see the available sources, then pin them with --lat/--cyr.

    """.data(using: .utf8)!)
    exit(1)
}

print("Latin    : \(sourceName(lat))  [\(sourceID(lat))]")
print("Cyrillic : \(sourceName(cyr))  [\(sourceID(cyr))]")

// MARK: - Key translation

// The Data buffer is copied into a long-lived allocation: returning a pointer
// out of Data.withUnsafeBytes (as the draft in instructions.md does) is
// undefined behaviour once the closure returns.
func getLayoutData(_ source: TISInputSource) -> UnsafePointer<UCKeyboardLayout>? {
    guard let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data
    guard !data.isEmpty else { return nil }
    let buffer = UnsafeMutableRawPointer.allocate(
        byteCount: data.count,
        alignment: MemoryLayout<UCKeyboardLayout>.alignment
    )
    data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: data.count)
    return UnsafePointer(buffer.assumingMemoryBound(to: UCKeyboardLayout.self))
}

/// One key press, as the layout reports it.
enum KeyOutput {
    case none
    case char(String)
    /// A dead key: `standalone` is what reaches the text when the next letter
    /// cannot take the accent, `state` is the state to compose with.
    case dead(standalone: String, state: UInt32)
}

let kVK_Space: UInt16 = 49

/// Raw translation.  Dead keys are *not* suppressed here — we want to see them.
func translate(_ keyCode: UInt16, _ modifiers: UInt32,
               _ layout: UnsafePointer<UCKeyboardLayout>, _ state: inout UInt32) -> String {
    let maxLen = 8
    var actualLen = 0
    var unicodeChars = [UniChar](repeating: 0, count: maxLen)
    let status = UCKeyTranslate(
        layout, keyCode, UInt16(kUCKeyActionDown),
        (modifiers >> 8) & 0xFF, UInt32(LMGetKbdType()),
        0, &state, maxLen, &actualLen, &unicodeChars
    )
    guard status == noErr, actualLen > 0 else { return "" }
    return String(utf16CodeUnits: unicodeChars, count: actualLen)
}

func classify(_ keyCode: UInt16, _ modifiers: UInt32,
              _ layout: UnsafePointer<UCKeyboardLayout>) -> KeyOutput {
    var state: UInt32 = 0
    let output = translate(keyCode, modifiers, layout, &state)
    if !output.isEmpty { return .char(output) }
    guard state != 0 else { return .none }
    // Type space after the dead key to see the accent on its own.
    var terminating = state
    let standalone = translate(kVK_Space, 0, layout, &terminating)
    return .dead(standalone: standalone, state: state)
}

/// What the dead key + this key compose into, if they compose at all.
func compose(_ deadState: UInt32, _ keyCode: UInt16, _ modifiers: UInt32,
             _ layout: UnsafePointer<UCKeyboardLayout>) -> String {
    var state = deadState
    return translate(keyCode, modifiers, layout, &state)
}

guard let latData = getLayoutData(lat), let cyrData = getLayoutData(cyr) else {
    FileHandle.standardError.write("Error: could not extract UCKeyboardLayout binary data.\n".data(using: .utf8)!)
    exit(1)
}

var engToCyr = [String: String]()
var cyrToEng = [String: String]()
var collisions = [String]()
var optionEntries = [(String, String)]()
var composedEntries = [(String, String)]()

let plainMods: [UInt32] = [0, UInt32(shiftKey)]
let optionMods: [UInt32] = [UInt32(optionKey), UInt32(optionKey) | UInt32(shiftKey)]

/// Plain and Shift first: these are the mappings that must round-trip, so they
/// own their slots.  Option-layer entries added afterwards only fill gaps.
for keyCode in UInt16(0)...UInt16(63) {
    for modifiers in plainMods {
        guard case .char(let latChar) = classify(keyCode, modifiers, latData),
              case .char(let cyrChar) = classify(keyCode, modifiers, cyrData),
              latChar != cyrChar else { continue }

        if let existing = engToCyr[latChar], existing != cyrChar {
            collisions.append("eng '\(latChar)' -> '\(existing)' kept, '\(cyrChar)' dropped (key \(keyCode))")
        } else {
            engToCyr[latChar] = cyrChar
        }
        if let existing = cyrToEng[cyrChar], existing != latChar {
            collisions.append("cyr '\(cyrChar)' -> '\(existing)' kept, '\(latChar)' dropped (key \(keyCode))")
        } else {
            cyrToEng[cyrChar] = latChar
        }
    }
}

/// Option and Option+Shift.  Typing Option+w in the Latin layout when you meant
/// the Cyrillic one produces ∑ where you wanted щ, so ∑ -> щ.  These never
/// overwrite a plain-layer mapping, and they only fill the reverse direction
/// where nothing claims it.
func addOptionMapping(_ latChar: String, _ cyrChar: String, composed: Bool = false) {
    guard !latChar.isEmpty, !cyrChar.isEmpty, latChar != cyrChar else { return }
    guard engToCyr[latChar] == nil else { return }
    engToCyr[latChar] = cyrChar
    if composed { composedEntries.append((latChar, cyrChar)) }
    else { optionEntries.append((latChar, cyrChar)) }
    if cyrChar.count == 1, cyrToEng[cyrChar] == nil { cyrToEng[cyrChar] = latChar }
}

// Pass 1: what a single Option chord produces.
var deadKeys = [(standalone: String, state: UInt32, cyr: String)]()

for keyCode in UInt16(0)...UInt16(63) {
    for modifiers in optionMods {
        guard case .char(let cyrChar) = classify(keyCode, modifiers, cyrData) else { continue }

        switch classify(keyCode, modifiers, latData) {
        case .char(let latChar):
            addOptionMapping(latChar, cyrChar)
        case .dead(let standalone, let deadState):
            addOptionMapping(standalone, cyrChar)          // ˆ on its own -> і
            deadKeys.append((standalone, deadState, cyrChar))
        case .none:
            continue
        }
    }
}

// Pass 2: dead key composed into the next letter (è -> ъе).  Second, so that a
// composed character never takes a slot a real Option chord needs.
for dead in deadKeys {
    for nextKey in UInt16(0)...UInt16(63) {
        for nextMods in plainMods {
            let composed = compose(dead.state, nextKey, nextMods, latData)
            guard composed.count == 1 else { continue }
            var plainState: UInt32 = 0
            let plain = translate(nextKey, nextMods, latData, &plainState)
            guard composed != plain,
                  case .char(let nextCyr) = classify(nextKey, nextMods, cyrData) else { continue }
            addOptionMapping(composed, dead.cyr + nextCyr, composed: true)
        }
    }
}

var oneWayApplied = [String]()
for (cyrChar, latChar) in ONE_WAY.sorted(by: { $0.key < $1.key }) {
    cyrToEng[cyrChar] = latChar
    if engToCyr[latChar] == nil { engToCyr[latChar] = cyrChar } else { oneWayApplied.append(cyrChar) }
}

// Latin characters that do not survive a round-trip, which is every Option-layer
// one: its Cyrillic letter is reached from a plain key instead.
let oneWayForward = engToCyr.filter { cyrToEng[$0.value] != $0.key }.keys.sorted()

let map = LayoutMap(
    engToCyr: engToCyr,
    cyrToEng: cyrToEng,
    oneWayCyrToEng: oneWayApplied.sorted(),
    oneWayEngToCyr: oneWayForward
)

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
guard let jsonData = try? encoder.encode(map) else {
    FileHandle.standardError.write("Error: could not encode the map to JSON.\n".data(using: .utf8)!)
    exit(1)
}

let outputURL = URL(fileURLWithPath: (outPath as NSString).expandingTildeInPath)
try? FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
do {
    try jsonData.write(to: outputURL)
} catch {
    FileHandle.standardError.write("Error writing \(outputURL.path): \(error)\n".data(using: .utf8)!)
    exit(1)
}

print("\nengToCyr: \(engToCyr.count) entries, cyrToEng: \(cyrToEng.count) entries")
let preview = engToCyr.sorted { $0.key < $1.key }.prefix(12).map { "\($0.key)->\($0.value)" }
print("preview : \(preview.joined(separator: " "))")
print("one-way : \(oneWayApplied.map { "\($0)->\(cyrToEng[$0]!)" }.joined(separator: " "))")
print("option  : \(optionEntries.count) entries, composed: \(composedEntries.count) entries")
if verbose {
    print("  option  : " + optionEntries.sorted { $0.0 < $1.0 }.map { "\($0.0)->\($0.1)" }.joined(separator: " "))
    print("  composed: " + composedEntries.sorted { $0.0 < $1.0 }.map { "\($0.0)->\($0.1)" }.joined(separator: " "))
}
if !collisions.isEmpty {
    print("\nCollisions (\(collisions.count)) — round-trips through these characters will not be lossless:")
    for c in collisions.prefix(20) { print("  \(c)") }
}
print("\nWrote \(outputURL.path)")
