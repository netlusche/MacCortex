import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Export einer Mappe: Format wählen, ggf. Passwort setzen, Speicherort wählen.
struct CollectionExportSheet: View {
    let collectionID: Int64
    let name: String

    @Environment(CollectionsController.self) private var collections
    @Environment(\.dismiss) private var dismiss
    @AppStorage("collectionExportFormat") private var format: CollectionExportFormat = .diskImage
    @State private var plan: CollectionExportPlan?
    @State private var loadError: String?
    @State private var password = ""
    @State private var repeated = ""
    @State private var phase: CollectionExporter.Phase?
    @State private var exportTask: Task<Void, Never>?
    @State private var exportError: String?
    @State private var result: URL?

    private var isRunning: Bool { exportTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let result {
                finished(result)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if let plan { notices(for: plan) }
                        formatChoice
                        if format.isEncrypted { passwordFields }
                        if let exportError {
                            Label(exportError, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(24)
                }
                .disabled(isRunning)
                Divider()
                footer
            }
        }
        .frame(width: 540)
        .frame(minHeight: 420, idealHeight: 780)
        .task { await loadPlan() }
        .onDisappear { exportTask?.cancel() }
    }

    // MARK: Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("„\(name)“ exportieren")
                .font(.title3.weight(.semibold))
            if let plan {
                Text(summaryLine(plan))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func summaryLine(_ plan: CollectionExportPlan) -> String {
        let count = plan.files.count == 1 ? "1 Dokument" : "\(plan.files.count) Dokumente"
        let size = ByteCountFormatter.string(fromByteCount: plan.totalBytes, countStyle: .file)
        if plan.isEmergency { return "\(count) · \(size) · Notfall-Übersicht als PDF, HTML und Markdown · Ordner je Kategorie" }
        return "\(count) · \(size) · Übersicht als PDF, HTML und Markdown"
    }

    @ViewBuilder
    private func notices(for plan: CollectionExportPlan) -> some View {
        if !plan.missing.isEmpty {
            Label {
                Text(plan.missing.count == 1
                     ? "„\(plan.missing[0])“ gibt es nicht mehr und wird weggelassen."
                     : "\(plan.missing.count) Dokumente gibt es nicht mehr und werden weggelassen: \(plan.missing.joined(separator: ", ")).")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.callout)
            .foregroundStyle(.orange)
        }
        if let emergency = plan.emergency, emergency.uncheckedCount > 0 {
            Label {
                Text(emergency.uncheckedCount == 1
                     ? "1 Eintrag ist nicht geprüft. Er kommt mit dem Hinweis „nicht geprüft“ in die Übersicht – prüfe ihn am besten vorher in der Übersicht."
                     : "\(emergency.uncheckedCount) Einträge sind nicht geprüft. Sie kommen mit dem Hinweis „nicht geprüft“ in die Übersicht – prüfe sie am besten vorher in der Übersicht.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.callout)
            .foregroundStyle(.orange)
        }
        if !plan.isEmergency, plan.overview.hasGeneratedText {
            Label("Die Übersicht enthält Texte deines Sprachmodells, die du nicht bearbeitet hast. Bitte prüfe sie, bevor du die Mappe weitergibst.", systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Format

    private var formatChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Format")
                .font(.headline)
            // Notfallmappen gibt es nur verschlüsselt.
            ForEach(plan?.formats ?? CollectionExportFormat.allCases) { option in
                FormatRow(format: option, isSelected: option == format) { format = option }
            }
        }
    }

    // MARK: Passwort

    private var passwordFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Passwort")
                .font(.headline)
            SecureField("Passwort", text: $password)
                .textFieldStyle(.roundedBorder)
            SecureField("Passwort wiederholen", text: $repeated)
                .textFieldStyle(.roundedBorder)
                .onSubmit(startExport)
            if let problem = passwordProblem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.orange)
            } else if password.count < 8 {
                Text("Tipp: Mindestens 8 Zeichen sind deutlich schwerer zu erraten.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("MacCortex speichert das Passwort nicht – ohne Passwort lässt sich der Export nicht mehr öffnen. Gib es dem Empfänger auf einem anderen Weg als die Datei.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var passwordProblem: String? {
        guard !repeated.isEmpty, repeated != password else { return nil }
        return "Die Passwörter stimmen nicht überein."
    }

    private var canExport: Bool {
        guard plan != nil, !isRunning else { return false }
        return !format.isEncrypted || (!password.isEmpty && password == repeated)
    }

    // MARK: Fußzeile

    private var footer: some View {
        HStack(spacing: 12) {
            if let phase {
                ProgressView(value: progressValue(phase))
                    .frame(width: 120)
                Text(progressText(phase))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            Button("Abbrechen") {
                if isRunning { exportTask?.cancel() } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            Button("Exportieren …", action: startExport)
                .keyboardShortcut(.defaultAction)
                .disabled(!canExport)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private func progressValue(_ phase: CollectionExporter.Phase) -> Double {
        switch phase {
        case .copying(let done, let total): 0.7 * Double(done) / Double(max(total, 1))
        case .overview: 0.75
        case .packing: 0.85
        }
    }

    private func progressText(_ phase: CollectionExporter.Phase) -> String {
        switch phase {
        case .copying(let done, let total): "Dokumente kopieren … \(done + 1) von \(total)"
        case .overview: "Übersicht erstellen …"
        case .packing(let format): format == .diskImage ? "Disk-Image verschlüsseln …" : "ZIP-Archiv erstellen …"
        }
    }

    // MARK: Fertig

    private func finished(_ url: URL) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text("Export fertig")
                .font(.title3.weight(.semibold))
            Text(url.lastPathComponent)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Im Finder zeigen") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                Button("Fertig") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    // MARK: Ablauf

    private func loadPlan() async {
        do {
            let loaded = try await collections.exportPlan(for: collectionID)
            if !loaded.formats.contains(format) { format = .diskImage }
            plan = loaded
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startExport() {
        guard canExport, let plan else { return }
        let panel = NSSavePanel()
        panel.title = "Mappe exportieren"
        panel.nameFieldStringValue = plan.suggestedFileName(for: format)
        panel.allowedContentTypes = [format == .diskImage ? .diskImage : .zip]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let format = format
        let password = format.isEncrypted ? password : nil
        exportError = nil
        exportTask = Task {
            defer {
                exportTask = nil
                phase = nil
            }
            do {
                try await CollectionExporter.export(plan, format: format, password: password, to: destination) { phase = $0 }
                result = destination
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { exportError = error.localizedDescription }
            }
        }
    }
}

// MARK: - Format-Zeile

private struct FormatRow: View {
    let format: CollectionExportFormat
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var showsInfo = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .font(.body)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(format.title)
                                .fontWeight(.medium)
                            if format == .diskImage {
                                Text("Empfohlen")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .foregroundStyle(Color.accentColor)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                            }
                        }
                        Label(format.security, systemImage: format.securityIcon)
                            .font(.callout)
                            .foregroundStyle(format == .plainZip || format == .classicZip ? Color.orange : Color.secondary)
                        Label(format.opening, systemImage: "person.crop.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])

            Button {
                showsInfo.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(format.details)
            .accessibilityLabel("Mehr zu „\(format.title)“")
            .popover(isPresented: $showsInfo, arrowEdge: .trailing) {
                Text(format.details)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 300, alignment: .leading)
                    .padding(14)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color(nsColor: .separatorColor))
        )
    }
}

private extension CollectionExportFormat {
    var title: String {
        switch self {
        case .diskImage: "Verschlüsseltes Disk-Image (.dmg)"
        case .aesZip: "ZIP mit AES-256"
        case .classicZip: "ZIP, klassisch verschlüsselt"
        case .plainZip: "ZIP ohne Verschlüsselung"
        }
    }

    var security: String {
        switch self {
        case .diskImage, .aesZip: "Sicherheit: hoch (AES-256)"
        case .classicZip: "Sicherheit: gering (ZipCrypto)"
        case .plainZip: "Sicherheit: keine"
        }
    }

    var securityIcon: String {
        switch self {
        case .diskImage, .aesZip: "lock.fill"
        case .classicZip: "lock.trianglebadge.exclamationmark"
        case .plainZip: "lock.open"
        }
    }

    var opening: String {
        switch self {
        case .diskImage: "Öffnen: auf dem Mac per Doppelklick, dann Passwort"
        case .aesZip: "Öffnen: mit 7-Zip (Windows) oder Keka (Mac)"
        case .classicZip: "Öffnen: fast überall per Doppelklick, dann Passwort"
        case .plainZip: "Öffnen: überall per Doppelklick"
        }
    }

    var details: String {
        switch self {
        case .diskImage:
            "Das Disk-Image öffnet sich auf dem Mac wie ein USB-Stick. Ohne Passwort ist nichts lesbar – auch nicht die Dateinamen. Unter Windows oder Linux lässt es sich nur mit Zusatzprogrammen öffnen."
        case .aesZip:
            "Starke Verschlüsselung der Inhalte; die Dateinamen im Archiv bleiben aber sichtbar. Das Archivierungsprogramm des Mac und der Windows-Explorer öffnen dieses Format meist nicht – der Empfänger braucht z. B. 7-Zip oder Keka."
        case .classicZip:
            "Öffnet sich mit fast jedem Programm. Die Verschlüsselung ist aber alt und lässt sich mit frei verfügbaren Werkzeugen knacken – sie schützt nur vor neugierigen Blicken. Die Dateinamen bleiben sichtbar."
        case .plainZip:
            "Jeder, der die Datei bekommt, kann alles lesen. Nur für Inhalte, die nicht vertraulich sind."
        }
    }
}
