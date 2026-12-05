import SwiftUI

/// Kapsel für Bereich und Filter (Chat-Eingabe, Suchfilter): grau, solange nichts eingeschränkt ist,
/// in Akzentfarbe, sobald ein Bereich oder Filter gilt.
extension View {
    func scopeChipStyle(isActive: Bool) -> some View {
        font(.hint)
            .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(isActive ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.6)))
            )
    }
}

/// Kapsel mit Menü und – wenn eingeschränkt – ✕ zum Zurücksetzen.
struct ScopeChip<MenuContent: View>: View {
    let title: String
    let systemImage: String
    let isActive: Bool
    let help: String
    let clearHelp: String
    /// Vorlese-Text des Menüs, falls er mehr sagen soll als der Titel.
    var accessibilityLabel: String? = nil
    let onClear: () -> Void
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        HStack(spacing: 4) {
            Menu {
                menu()
            } label: {
                Label(title, systemImage: systemImage)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(help)
            .accessibilityLabel(Text(accessibilityLabel ?? title))

            if isActive {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .help(clearHelp)
                .accessibilityLabel(clearHelp)
            }
        }
        .scopeChipStyle(isActive: isActive)
    }
}

/// Menüeintrag mit Häkchen, wenn er gewählt ist.
struct CheckedMenuButton: View {
    let title: String
    let isChecked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isChecked {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// Gewählte Ordner im Menü eines Bereichs- oder Filter-Chips – erst ab zwei Ordnern, je Ordner ein Untermenü
/// zum Entfernen oder Beschränken. Gleiche Namen bekommen den übergeordneten Ordner in Klammern.
struct SelectedFoldersSection: View {
    let folders: [String]
    let onRemove: (String) -> Void
    let onOnly: (String) -> Void

    var body: some View {
        if folders.count > 1 {
            let names = CollectionFolders.distinctNames(folders)
            Section("Selected Folders") {
                ForEach(folders, id: \.self) { folder in
                    Menu {
                        Button("Remove from Selection") { onRemove(folder) }
                        Button("Only This Folder") { onOnly(folder) }
                    } label: {
                        Label(names[folder] ?? CollectionFolders.displayName(folder), systemImage: "folder")
                    }
                }
            }
        }
    }
}
