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
            Text("Export “\(name)”")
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
        let count = plan.files.count == 1 ? String(localized: "1 document") : String(localized: "\(plan.files.count) documents")
        let size = ByteCountFormatter.string(fromByteCount: plan.totalBytes, countStyle: .file)
        if plan.isEmergency {
            return String(localized: "\(count) · \(size) · Emergency overview as PDF, HTML and Markdown · Folder per category")
        }
        return String(localized: "\(count) · \(size) · Overview as PDF, HTML and Markdown")
    }

    @ViewBuilder
    private func notices(for plan: CollectionExportPlan) -> some View {
        if !plan.missing.isEmpty {
            Label {
                Text(plan.missing.count == 1
                     ? String(localized: "“\(plan.missing[0])” no longer exists and will be left out.")
                     : String(localized: "\(plan.missing.count) documents no longer exist and will be left out: \(plan.missing.joined(separator: ", ")).")
                )
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.callout)
            .foregroundStyle(.orange)
        }
        if let emergency = plan.emergency, emergency.uncheckedCount > 0 {
            Label {
                Text(emergency.uncheckedCount == 1
                     ? String(localized: "1 entry is not checked. It goes into the overview marked “not checked” – best check it in the overview first.")
                     : String(localized: "\(emergency.uncheckedCount) entries are not checked. They go into the overview marked “not checked” – best check them in the overview first.")
                )
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.callout)
            .foregroundStyle(.orange)
        }
        if !plan.isEmergency, plan.overview.hasGeneratedText {
            Label("The overview contains texts from your language model that you haven’t edited. Please review them before you share the collection.", systemImage: "info.circle")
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
            Text("Password")
                .font(.headline)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
            SecureField("Repeat Password", text: $repeated)
                .textFieldStyle(.roundedBorder)
                .onSubmit(startExport)
            if let problem = passwordProblem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.orange)
            } else if password.count < 8 {
                Text("Tip: At least 8 characters are much harder to guess.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("MacCortex doesn’t store the password – without it, the export can’t be opened. Give it to the recipient through a different channel than the file.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var passwordProblem: String? {
        guard !repeated.isEmpty, repeated != password else { return nil }
        return String(localized: "The passwords don’t match.")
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
            Button("Cancel") {
                if isRunning { exportTask?.cancel() } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            Button("Export …", action: startExport)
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
        case .copying(let done, let total): String(localized: "Copying documents … \(done + 1) of \(total)")
        case .overview: String(localized: "Creating overview …")
        case .packing(let format): format == .diskImage ? String(localized: "Encrypting disk image …") : String(localized: "Creating ZIP archive …")
        }
    }

    // MARK: Fertig

    private func finished(_ url: URL) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text("Export Finished")
                .font(.title3.weight(.semibold))
            Text(url.lastPathComponent)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                Button("Done") { dismiss() }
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
        panel.title = String(localized: "Export Collection")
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
                                Text("Recommended")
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
            .accessibilityLabel("More about “\(format.title)”")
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
        case .diskImage: String(localized: "Encrypted Disk Image (.dmg)")
        case .aesZip: String(localized: "ZIP with AES-256")
        case .classicZip: String(localized: "ZIP, Classic Encryption")
        case .plainZip: String(localized: "ZIP without Encryption")
        }
    }

    var security: String {
        switch self {
        case .diskImage, .aesZip: String(localized: "Security: high (AES-256)")
        case .classicZip: String(localized: "Security: low (ZipCrypto)")
        case .plainZip: String(localized: "Security: none")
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
        case .diskImage: String(localized: "Opening: double-click on a Mac, then password")
        case .aesZip: String(localized: "Opening: with 7-Zip (Windows) or Keka (Mac)")
        case .classicZip: String(localized: "Opening: double-click almost anywhere, then password")
        case .plainZip: String(localized: "Opening: double-click anywhere")
        }
    }

    var details: String {
        switch self {
        case .diskImage:
            String(localized: "The disk image opens on a Mac like a USB stick. Without the password nothing is readable – not even the file names. On Windows or Linux it can only be opened with additional software.")
        case .aesZip:
            String(localized: "Strong encryption of the contents; the file names in the archive remain visible, though. The Mac’s Archive Utility and Windows Explorer usually can’t open this format – the recipient needs e.g. 7-Zip or Keka.")
        case .classicZip:
            String(localized: "Opens with almost any program. But the encryption is old and can be cracked with freely available tools – it only protects against curious eyes. The file names remain visible.")
        case .plainZip:
            String(localized: "Anyone who gets the file can read everything. Only for content that isn’t confidential.")
        }
    }
}
