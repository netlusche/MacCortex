import AppKit
import SwiftUI

/// „Suchbereich“ einer Mappe: ganzer Index oder nur bestimmte Ordner (samt Unterordnern).
/// Wählbar sind nur Ordner, die im Index liegen – andere werden mit Hinweis abgewiesen.
struct SearchScopeSection: View {
    @Binding var isRestricted: Bool
    @Binding var folders: [String]

    @Environment(AppSettings.self) private var settings
    /// Zuletzt abgewiesene Ordner (nicht im Index).
    @State private var rejected: [String] = []

    /// Eingeschaltete Ordner des Index.
    private var indexedRoots: [String] { ScopeFolders.indexedRoots(settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Suchbereich")
                .font(.headline)
            Picker("Suchbereich", selection: $isRestricted) {
                Text("Alle Ordner im Index").tag(false)
                Text("Nur bestimmte Ordner").tag(true)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            .labelsHidden()

            // Immer gleich hoch: Ein Blatt passt seine Höhe unter macOS nicht verlässlich an, wenn Inhalt
            // dazukommt (Titel und Knöpfe würden abgeschnitten). Die Liste scrollt deshalb, und Hinweise
            // ersetzen den Text neben dem Knopf. Bei „Alle Ordner“ zeigt sie, was das heißt: die Ordner des Index.
            ScrollView {
                VStack(spacing: 0) {
                    let shown = isRestricted ? folders : indexedRoots
                    ForEach(shown, id: \.self) { folder in
                        folderRow(folder, removable: isRestricted)
                        if folder != shown.last {
                            Divider()
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 104)
            .overlay {
                if isRestricted, folders.isEmpty {
                    Text("Noch kein Ordner gewählt")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button("Ordner wählen …", action: chooseFolders)
                    .disabled(!isRestricted)
                Group {
                    if isRestricted, !rejected.isEmpty {
                        // Zeichen statt Symbol: gleiche Zeilenhöhe wie der normale Hinweis, damit nichts verrutscht.
                        Text("⚠︎ ").foregroundStyle(.orange)
                            + Text(rejectedMessage)
                    } else {
                        Text(caption)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var caption: String {
        if !isRestricted { return "Durchsucht alles, was MacCortex indexiert – Ordner verwaltest du unter Übersicht → Ordner." }
        return folders.isEmpty
            ? "Wähle mindestens einen Ordner – Unterordner werden mit durchsucht."
            : "Unterordner werden mit durchsucht."
    }

    private func folderRow(_ folder: String, removable: Bool) -> some View {
        ScopeFolderRow(
            folder: folder, isIndexed: ScopeFolders.isIndexed(folder, roots: indexedRoots), removable: removable
        ) {
            folders.removeAll { $0 == folder }
        }
    }

    private var rejectedMessage: String { ScopeFolders.rejectedMessage(rejected) }

    private func chooseFolders() {
        guard let choice = ScopeFolders.choose(
            message: "Wähle Ordner aus deinem Index, die diese Mappe durchsuchen soll.", roots: indexedRoots
        ) else { return }
        rejected = choice.rejected
        folders = CollectionFolders.withoutNested(folders + choice.accepted)
    }

    /// Liegt der Ordner in einem eingeschalteten Ordner des Index (oder ist er einer)?
    nonisolated static func isIndexed(_ folder: String, roots: [String]) -> Bool {
        ScopeFolders.isIndexed(folder, roots: roots)
    }
}

// MARK: Gemeinsame Bausteine (Mappe und Kategorien)

/// Ordnerauswahl für Suchbereiche: nur Ordner im Index, doppelte und verschachtelte werden zusammengefasst.
enum ScopeFolders {
    /// Liegt der Ordner in einem eingeschalteten Ordner des Index (oder ist er einer)?
    nonisolated static func isIndexed(_ folder: String, roots: [String]) -> Bool {
        let folder = CollectionFolders.normalized(folder)
        return roots.contains { folder == $0 || folder.hasPrefix($0 + "/") }
    }

    /// Eingeschaltete Ordner des Index.
    @MainActor static func indexedRoots(_ settings: AppSettings) -> [String] {
        settings.folders.filter(\.isEnabled).map { CollectionFolders.normalized($0.path) }
    }

    /// Öffnet das Auswahlfenster von macOS. - Returns: nil bei Abbrechen.
    @MainActor static func choose(message: String, roots: [String]) -> (accepted: [String], rejected: [String])? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Wählen"
        panel.message = message
        if let first = roots.first { panel.directoryURL = URL(fileURLWithPath: first, isDirectory: true) }
        guard panel.runModal() == .OK else { return nil }
        let chosen = panel.urls.map { CollectionFolders.normalized($0.standardizedFileURL.path) }
        return (chosen.filter { isIndexed($0, roots: roots) }, chosen.filter { !isIndexed($0, roots: roots) })
    }

    static func rejectedMessage(_ rejected: [String]) -> String {
        let names = rejected.prefix(3).map { "„\(CollectionFolders.displayName($0))“" }.joined(separator: ", ")
        let verb = rejected.count == 1 ? "liegt" : "liegen"
        return "\(names) \(verb) nicht im Index – füge den Ordner unter Übersicht → Ordner hinzu."
    }
}

/// Eine Zeile im Suchbereich: Ordner mit Pfad, Warnung, wenn er nicht (mehr) im Index liegt, und ✕ zum Entfernen.
struct ScopeFolderRow: View {
    let folder: String
    let isIndexed: Bool
    var removable = true
    var compact = false
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isIndexed ? "folder" : "exclamationmark.triangle")
                .foregroundStyle(!isIndexed ? .orange : removable ? Color.accentColor : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(CollectionFolders.displayName(folder))
                    .foregroundStyle(removable ? .primary : .secondary)
                    .lineLimit(1)
                Text(isIndexed ? CollectionFolders.displayPath(folder) : "Nicht mehr im Index – wird nicht durchsucht")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if removable {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Aus dem Suchbereich entfernen")
                .accessibilityLabel("„\(CollectionFolders.displayName(folder))“ aus dem Suchbereich entfernen")
            }
        }
        .padding(.vertical, compact ? 4 : 6)
        .help(CollectionFolders.displayPath(folder))
    }
}

/// Suchbereich einer Kategorie im Kategorien-Blatt: wie übergeordnet (Standard) oder nur bestimmte Ordner.
/// Ein eigener Bereich ersetzt den übergeordneten. Ohne gewählten Ordner gilt wieder der übergeordnete.
struct CategoryScopeControl: View {
    @Binding var folders: [String]
    /// z. B. „Wie die Mappe“ oder „Wie „Versicherungen““.
    let inheritedTitle: String

    @Environment(AppSettings.self) private var settings
    @State private var ownScope = false
    @State private var rejected: [String] = []

    private var roots: [String] { ScopeFolders.indexedRoots(settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Suchbereich")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("Suchbereich", selection: $ownScope) {
                    Text(inheritedTitle).tag(false)
                    Text("Nur bestimmte Ordner").tag(true)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            if ownScope {
                if !folders.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(folders, id: \.self) { folder in
                            ScopeFolderRow(
                                folder: folder, isIndexed: ScopeFolders.isIndexed(folder, roots: roots), compact: true
                            ) {
                                folders.removeAll { $0 == folder }
                            }
                            if folder != folders.last {
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button("Ordner wählen …") {
                        guard let choice = ScopeFolders.choose(
                            message: "Wähle Ordner aus deinem Index, die diese Kategorie durchsuchen soll.", roots: roots
                        ) else { return }
                        rejected = choice.rejected
                        folders = CollectionFolders.withoutNested(folders + choice.accepted)
                    }
                    Group {
                        if !rejected.isEmpty {
                            Text("⚠︎ ").foregroundStyle(.orange) + Text(ScopeFolders.rejectedMessage(rejected))
                        } else {
                            Text(folders.isEmpty
                                 ? "Ohne Ordner gilt der übergeordnete Suchbereich."
                                 : "Ersetzt den übergeordneten Suchbereich; Unterordner werden mit durchsucht.")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { ownScope = !folders.isEmpty }
        .onChange(of: ownScope) { _, own in
            if !own {
                folders = []
                rejected = []
            }
        }
    }
}

/// Dezenter Hinweis in der Mappe, wenn sie nur bestimmte Ordner durchsucht – erklärt, warum wenig gefunden wird.
struct SearchScopeHint: View {
    let folders: [String]

    var body: some View {
        if !folders.isEmpty {
            Label {
                Text("Durchsucht nur: " + folders.map(CollectionFolders.displayName).joined(separator: ", "))
                    .lineLimit(1)
                    .truncationMode(.tail)
            } icon: {
                Image(systemName: "scope")
            }
            .foregroundStyle(.secondary)
            .help("Suchbereich: " + folders.map(CollectionFolders.displayPath).joined(separator: ", ")
                  + " – ändern unter „Bearbeiten …“")
        }
    }
}
