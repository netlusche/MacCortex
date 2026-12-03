import AppKit
import Carbon.HIToolbox

/// Wählbare globale Tastenkürzel (bewusst feste Auswahl statt freier Aufnahme).
enum HotKeyShortcut: String, CaseIterable, Identifiable, Sendable {
    case optionSpace
    case optionCommandSpace
    case shiftCommandSpace
    case controlOptionSpace
    case off

    static let `default` = HotKeyShortcut.optionSpace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionSpace: String(localized: "⌥ Space")
        case .optionCommandSpace: String(localized: "⌥⌘ Space")
        case .shiftCommandSpace: String(localized: "⇧⌘ Space")
        case .controlOptionSpace: String(localized: "⌃⌥ Space")
        case .off: String(localized: "Off")
        }
    }

    /// Kurzform für Menüs, z. B. „⌥Space“.
    var shortTitle: String? {
        switch self {
        case .optionSpace: "⌥Space"
        case .optionCommandSpace: "⌥⌘Space"
        case .shiftCommandSpace: "⇧⌘Space"
        case .controlOptionSpace: "⌃⌥Space"
        case .off: nil
        }
    }

    var keyCode: UInt32 { UInt32(kVK_Space) }

    /// Modifier im Carbon-Format für `RegisterEventHotKey`.
    var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: UInt32(optionKey)
        case .optionCommandSpace: UInt32(optionKey | cmdKey)
        case .shiftCommandSpace: UInt32(shiftKey | cmdKey)
        case .controlOptionSpace: UInt32(controlKey | optionKey)
        case .off: 0
        }
    }

    /// Modifier im Cocoa-Format, wie macOS sie in `com.apple.symbolichotkeys` speichert.
    var cocoaModifierFlags: Int {
        switch self {
        case .optionSpace: 524_288
        case .optionCommandSpace: 524_288 + 1_048_576
        case .shiftCommandSpace: 131_072 + 1_048_576
        case .controlOptionSpace: 262_144 + 524_288
        case .off: 0
        }
    }
}

/// Prüft, ob ein Kürzel bereits durch einen aktiven macOS-Systemkurzbefehl belegt ist
/// (z. B. ⌥⌘Space = „Finder-Suchfenster einblenden“).
enum SystemShortcuts {
    static func conflict(for shortcut: HotKeyShortcut) -> Bool {
        let hotKeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
        return conflict(for: shortcut, in: hotKeys)
    }

    static func conflict(for shortcut: HotKeyShortcut, in hotKeys: [String: Any]) -> Bool {
        guard shortcut != .off else { return false }
        return hotKeys.values.contains { entry in
            guard let entry = entry as? [String: Any],
                  (entry["enabled"] as? Bool) == true || (entry["enabled"] as? Int) == 1,
                  let value = entry["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [Int], parameters.count >= 3
            else { return false }
            return parameters[1] == Int(shortcut.keyCode) && parameters[2] == shortcut.cocoaModifierFlags
        }
    }
}

/// Registriert genau ein globales Tastenkürzel über die Carbon-API.
/// Braucht – anders als ein Event-Tap – keine Bedienungshilfen-Berechtigung.
@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    var onPress: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    private init() {}

    /// Ersetzt das bisherige Kürzel. `false`, wenn macOS die Registrierung ablehnt.
    @discardableResult
    func register(_ shortcut: HotKeyShortcut) -> Bool {
        unregister()
        guard shortcut != .off else { return true }
        installHandlerIfNeeded()

        let identifier = EventHotKeyID(signature: OSType(0x4D43_5458), id: 1) // „MCTX“
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.carbonModifiers, identifier,
            GetApplicationEventTarget(), 0, &hotKeyRef
        )
        return status == noErr
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            // Carbon liefert Hotkey-Ereignisse auf dem Haupt-Thread.
            MainActor.assumeIsolated { HotKeyManager.shared.onPress?() }
            return noErr
        }, 1, &eventType, nil, &handlerRef)
    }
}
