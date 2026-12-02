import AppKit
import SwiftUI

/// Übersicht einer Mappe: Themen-Zusammenfassung und nummerierte Dokumente mit Kurzbeschreibung.
/// Beides schreibt das lokale Sprachmodell vor; der Nutzer prüft und bearbeitet.
struct CollectionOverviewView: View {
    let id: Int64
    /// Dokument, das gerade in der Vorschau zu sehen ist.
    var previewedPath: String?
    let onPreview: (String) -> Void

    @Environment(CollectionsController.self) private var collections
    @State private var editingSummary = false
    @State private var summaryDraft = ""
    @State private var editingPath: String?
    @State private var descriptionDraft = ""
    @State private var confirmsRegenerate = false
    @State private var pdf: OverviewPDF?
    @State private var rendersPDF = false
    @State private var pdfError: String?
    @State private var exporting = false

    private var documents: [CollectionItem] { collections.overviewItems }
    private var collection: DocumentCollection? { collections.openCollection }
    private var job: CollectionsController.TextJob? { collections.textJobs[id] }

    var body: some View {
        if documents.isEmpty {
            ContentUnavailableView(
                "Noch nichts in der Mappe",
                systemImage: "doc.text",
                description: Text("Nimm unter „Dokumente“ Vorschläge auf – dann entsteht hier die Übersicht mit Zusammenfassung und Kurzbeschreibungen.")
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    actionBar
                    notices
                    summarySection
                    documentsSection
                    Label(
                        "Zusammenfassung und Beschreibungen schreibt dein lokales Sprachmodell aus deinen Dokumenten. Bitte prüfe sie, bevor du die Mappe weitergibst.",
                        systemImage: "info.circle"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: ContentWidth.reading, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .environment(\.openURL, OpenURLAction { url in
                // Verweise [n] in der Zusammenfassung öffnen das Dokument in der Vorschau.
                guard url.scheme == CollectionPrompt.documentScheme, let number = Int(url.host() ?? ""),
                      documents.indices.contains(number - 1)
                else { return .systemAction }
                onPreview(documents[number - 1].path)
                return .handled
            })
            .sheet(item: $pdf) { pdf in
                OverviewPDFSheet(pdf: pdf)
            }
            .sheet(isPresented: $exporting) {
                CollectionExportSheet(collectionID: id, name: collection?.name ?? "Mappe")
            }
            .confirmationDialog("Eigene Fassung überschreiben?", isPresented: $confirmsRegenerate) {
                Button("Neu erstellen", role: .destructive) { collections.generateSummary(in: id) }
            } message: {
                Text("Du hast die Zusammenfassung bearbeitet. Eine neue Fassung ersetzt deinen Text.")
            }
        }
    }

    // MARK: Aktionen

    private var actionBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            if rendersPDF {
                ProgressView()
                    .controlSize(.small)
            }
            Button {
                showPDF()
            } label: {
                Label("Als PDF ansehen", systemImage: "doc.richtext")
            }
            .disabled(rendersPDF)
            .help("Zeigt die Übersicht so, wie sie als PDF in die Mappe kommt")
            Button {
                exporting = true
            } label: {
                Label("Exportieren …", systemImage: "square.and.arrow.up")
            }
            .help("Mappe mit Übersicht und Dokumenten als Disk-Image oder ZIP sichern")
        }
        .padding(.bottom, -16)
    }

    private func showPDF() {
        rendersPDF = true
        pdfError = nil
        Task {
            defer { rendersPDF = false }
            do {
                pdf = OverviewPDF(url: try await collections.overviewPDF(for: id))
            } catch {
                pdfError = error.localizedDescription
            }
        }
    }

    // MARK: Hinweise

    @ViewBuilder
    private var notices: some View {
        if let pdfError {
            Label(pdfError, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
        if let problem = collections.chatModelProblem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        }
        if let error = collections.textErrors[id] {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }

    // MARK: Zusammenfassung

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Zusammenfassung")
                    .font(.title3.weight(.semibold))
                if let summary = collection?.summary {
                    OriginBadge(isEdited: summary.isEdited, date: summary.createdAt)
                }
                Spacer(minLength: 8)
                Toggle("In Übersicht aufnehmen", isOn: Binding(
                    get: { collection?.includeSummary ?? true },
                    set: { include in Task { await collections.setIncludeSummary(include, in: id) } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.callout)
            }

            if job?.kind == .summary {
                working("Schreibe die Zusammenfassung …")
            } else if editingSummary {
                editor(text: $summaryDraft, minHeight: 180, hint: "Verweise wie [2] beziehen sich auf die Nummern der Dokumente unten.") {
                    editingSummary = false
                } onSave: {
                    let text = summaryDraft
                    editingSummary = false
                    Task { await collections.saveSummary(text, in: id) }
                }
            } else if let summary = collection?.summary {
                let shown = CollectionPrompt.renumbered(summary, order: documents.map(\.path))
                Text(markdown(CollectionPrompt.linkified(shown.text, documentCount: documents.count)))
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(collection?.includeSummary == false ? 0.5 : 1)
                if shown.missing > 0 {
                    Label(
                        "Die Zusammenfassung bezieht sich auf Dokumente, die nicht mehr in der Mappe sind ([?]). Erstelle sie neu oder passe sie an.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
                HStack(spacing: 12) {
                    Button {
                        summaryDraft = shown.text
                        editingSummary = true
                    } label: {
                        Label("Bearbeiten", systemImage: "pencil")
                    }
                    Button {
                        if summary.isEdited { confirmsRegenerate = true } else { collections.generateSummary(in: id) }
                    } label: {
                        Label("Neu erstellen", systemImage: "arrow.clockwise")
                    }
                    .disabled(job != nil || collections.chatModelProblem != nil)
                }
                .controlSize(.small)
            } else {
                Text("Noch keine Zusammenfassung. MacCortex schreibt sie aus den aufgenommenen Dokumenten – mit Verweisen auf die Liste unten.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Zusammenfassung erstellen") { collections.generateSummary(in: id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(job != nil || collections.chatModelProblem != nil)
            }
        }
    }

    // MARK: Dokumente

    private var documentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Dokumente (\(documents.count))")
                    .font(.title3.weight(.semibold))
                Spacer(minLength: 8)
                if let job, job.kind == .descriptions {
                    ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                        .frame(width: 120)
                    Text("\(job.done) von \(job.total)")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Abbrechen") { collections.cancelTextJob(id) }
                } else if !collections.missingDescriptions.isEmpty {
                    let missing = collections.missingDescriptions.count
                    Button(missing == 1 ? "Beschreibung erstellen (1 fehlt)" : "Beschreibungen erstellen (\(missing) fehlen)") {
                        collections.generateDescriptions(in: id)
                    }
                    .disabled(job != nil || collections.chatModelProblem != nil)
                    .help("Schreibt für jedes Dokument ohne Beschreibung 1–2 Sätze – deine eigenen Texte bleiben unverändert.")
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(documents.enumerated()), id: \.element.id) { offset, item in
                    if offset > 0 { Divider() }
                    documentRow(number: offset + 1, item: item)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func documentRow(number: Int, item: CollectionItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)

            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button(item.fileName) { onPreview(item.path) }
                        .buttonStyle(.plain)
                        .font(.headline)
                        .foregroundStyle(previewedPath == item.path ? Color.accentColor : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help("In der Vorschau zeigen")
                    if let location = item.location {
                        Text(location)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    if item.descriptionEdited {
                        Text("bearbeitet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if editingPath == item.path {
                    editor(text: $descriptionDraft, minHeight: 70, hint: "Leer lassen, um die Beschreibung später automatisch neu zu erstellen.") {
                        editingPath = nil
                    } onSave: {
                        let text = descriptionDraft
                        editingPath = nil
                        Task { await collections.saveDescription(text, path: item.path, in: id) }
                    }
                } else if let description = item.description, !description.isEmpty {
                    Text(description)
                        .font(.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Noch keine Beschreibung")
                        .font(.body)
                        .italic()
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            Button {
                descriptionDraft = item.description ?? ""
                editingPath = item.path
            } label: {
                Image(systemName: "pencil")
                    .font(.body)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Beschreibung bearbeiten")
            .accessibilityLabel("Beschreibung bearbeiten")
            .disabled(editingPath == item.path)
        }
    }

    // MARK: Bausteine

    private func working(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Abbrechen") { collections.cancelTextJob(id) }
                .buttonStyle(.link)
                .font(.callout)
        }
    }

    private func editor(
        text: Binding<String>, minHeight: CGFloat, hint: String,
        onCancel: @escaping () -> Void, onSave: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: minHeight)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.tertiary))
            HStack {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Abbrechen", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Sichern", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .controlSize(.small)
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

/// „Automatisch erstellt · 1. Dez., 23:40“ oder „Von dir bearbeitet“.
private struct OriginBadge: View {
    let isEdited: Bool
    let date: Date

    var body: some View {
        Text(isEdited ? "Von dir bearbeitet" : "Automatisch erstellt · " + date.formatted(date: .abbreviated, time: .shortened))
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(isEdited ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
            .overlay(Capsule().strokeBorder(isEdited ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor.opacity(0.5))))
            .help(isEdited ? "Du hast diesen Text geändert." : "Vom lokalen Sprachmodell erstellt – bitte prüfen.")
    }
}
