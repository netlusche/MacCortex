import AppKit
import Carbon.HIToolbox
import Testing
@testable import MacCortex

@Suite("Hotkey & Start")
struct SystemIntegrationTests {
    @Test func mapsShortcutsToCarbonAndCocoaModifiers() {
        #expect(HotKeyShortcut.default == .optionSpace)
        #expect(HotKeyShortcut.optionSpace.keyCode == UInt32(kVK_Space))
        #expect(HotKeyShortcut.optionSpace.carbonModifiers == UInt32(optionKey))
        #expect(HotKeyShortcut.optionCommandSpace.carbonModifiers == UInt32(optionKey | cmdKey))
        #expect(HotKeyShortcut.optionCommandSpace.cocoaModifierFlags == 1_572_864)
        #expect(HotKeyShortcut.off.shortTitle == nil)
    }

    @Test func detectsConflictWithEnabledSystemShortcut() {
        // So speichert macOS „Finder-Suchfenster einblenden“ (⌥⌘Space) und Spotlight (⌘Space).
        let hotKeys: [String: Any] = [
            "64": ["enabled": true, "value": ["parameters": [65535, 49, 1_048_576], "type": "standard"]],
            "65": ["enabled": 1, "value": ["parameters": [65535, 49, 1_572_864], "type": "standard"]],
            "61": ["enabled": false, "value": ["parameters": [65535, 49, 786_432], "type": "standard"]]
        ]
        #expect(SystemShortcuts.conflict(for: .optionCommandSpace, in: hotKeys))
        #expect(!SystemShortcuts.conflict(for: .optionSpace, in: hotKeys))
        #expect(!SystemShortcuts.conflict(for: .controlOptionSpace, in: hotKeys)) // deaktiviert
        #expect(!SystemShortcuts.conflict(for: .off, in: hotKeys))
    }

    @MainActor
    @Test func recognizesLoginItemLaunchEvent() {
        func openEvent(loginItem: Bool) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
            )
            if loginItem {
                event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
            }
            return event
        }
        #expect(LaunchContext.isLoginItemEvent(openEvent(loginItem: true)))
        #expect(!LaunchContext.isLoginItemEvent(openEvent(loginItem: false)))
    }

    @MainActor
    @Test func syncsOnStartOnlyWhenAllowed() {
        // Normaler Start: synchronisieren (Ollama darf gestartet werden).
        #expect(IndexingController.shouldSyncOnStart(hasEnabledFolders: true, allowOllamaLaunch: true, ollamaConnected: false))
        // Start per Anmeldung: nur wenn Ollama schon läuft.
        #expect(!IndexingController.shouldSyncOnStart(hasEnabledFolders: true, allowOllamaLaunch: false, ollamaConnected: false))
        #expect(IndexingController.shouldSyncOnStart(hasEnabledFolders: true, allowOllamaLaunch: false, ollamaConnected: true))
        // Ohne aktive Ordner nie.
        #expect(!IndexingController.shouldSyncOnStart(hasEnabledFolders: false, allowOllamaLaunch: true, ollamaConnected: true))
    }
}
