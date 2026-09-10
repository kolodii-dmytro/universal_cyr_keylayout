### 🎯 ROLE & OBJECTIVE
Ты — senior-инженер по автоматизации macOS. Твоя задача — развернуть и настроить локальную систему перекодировки выделенного текста (`Layout Switcher`) для пользователя macOS. 

Система состоит из двух частей:
1. Swift CLI CLI-генератора карт соответствия клавиш (`generate_map.swift`), который считывает раскладки из C-API macOS и создает кэш `~/.cache/layout_mappings.json`.
2. Python-скрипта конвертера (`convert_layout.py`), который мгновенно заменяет выделенный текст по вызову из macOS Shortcuts.

---

### 📂 STEP 1: PROJECT SETUP
1. Создай директорию проекта: `mkdir -p ~/Developer/layout-switcher && cd ~/Developer/layout-switcher`.
2. Создай файл `generate_map.swift` со следующим кодом:

```swift
import Foundation
import Carbon

struct LayoutMap: Codable {
    var engToCyr: [String: String]
    var cyrToEng: [String: String]
}

func getKeyboardLayouts() -> (TISInputSource?, TISInputSource?) {
    let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary
    guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
        return (nil, nil)
    }

    var latSource: TISInputSource?
    var cyrSource: TISInputSource?

    for source in sources {
        guard let isSelectableProperty = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) else { continue }
        let isSelectable = Unmanaged<CFBoolean>.fromOpaque(isSelectableProperty).takeUnretainedValue()
        if !CFBooleanGetValue(isSelectable) { continue }

        guard let idProperty = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { continue }
        let sourceID = Unmanaged<CFString>.fromOpaque(idProperty).takeUnretainedValue() as String

        if sourceID.contains("US") || sourceID.contains("ABC") || sourceID.contains("ANSI") {
            latSource = source
        } else if !sourceID.contains("Japanese") && !sourceID.contains("Chinese") {
            cyrSource = source
        }
    }
    return (latSource, cyrSource)
}

func getChar(for keyCode: UInt16, shift: Bool, layoutData: UnsafePointer<UCKeyboardLayout>) -> String? {
    var deadKeyState: UInt32 = 0
    let maxLen = 4
    var actualLen = 0
    var unicodeChars = [UniChar](repeating: 0, count: maxLen)
    let modifierState: UInt32 = shift ? (1 << 1) : 0

    let status = UCKeyTranslate(
        layoutData,
        keyCode,
        UInt16(kUCKeyActionDown),
        modifierState >> 8,
        UInt32(LMGetKbdType()),
        OptionBits(kUCKeyTranslateNoDeadKeysBit),
        &deadKeyState,
        maxLen,
        &actualLen,
        &unicodeChars
    )

    if status == noErr && actualLen > 0 {
        return String(utf16CodeUnits: unicodeChars, count: actualLen)
    }
    return nil
}

let (latSource, cyrSource) = getKeyboardLayouts()

guard let lat = latSource, let cyr = cyrSource else {
    print("Error: Could not detect both Latin and Cyrillic keyboard layouts.")
    exit(1)
}

func getLayoutData(_ source: TISInputSource) -> UnsafePointer<UCKeyboardLayout>? {
    guard let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data
    return data.withUnsafeBytes { $0.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) }
}

guard let latData = getLayoutData(lat), let cyrData = getLayoutData(cyr) else {
    print("Error: Could not extract UCKeyboardLayout binary data.")
    exit(1)
}

var engToCyr = [String: String]()
var cyrToEng = [String: String]()

for keyCode in UInt16(0)...UInt16(63) {
    for shift in [false, true] {
        if let latChar = getChar(for: keyCode, shift: shift, layoutData: latData),
           let cyrChar = getChar(for: keyCode, shift: shift, layoutData: cyrData),
           latChar != cyrChar {
            engToCyr[latChar] = cyrChar
            cyrToEng[cyrChar] = latChar
        }
    }
}

let map = LayoutMap(engToCyr: engToCyr, cyrToEng: cyrToEng)
let cacheDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache")
try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
let outputFile = cacheDir.appendingPathComponent("layout_mappings.json")

let encoder = JSONEncoder()
encoder.outputFormatting = .prettyPrinted
if let jsonData = try? encoder.encode(map) {
    try? jsonData.write(to: outputFile)
    print("Successfully generated layout map at: \(outputFile.path)")
}