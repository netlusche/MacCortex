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
                "Nothing in the collection yet",
                systemImage: "doc.text",
                description: Text("Add suggestions under “Documents” – then the overview with a summary and short descriptions appears here.")
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    actionBar
                    notices
                    summarySection
                    documentsSection
                    Label(
                        "Your local language model writes the summary and descriptions from your documents. Please review them before you share the collection.",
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
                CollectionExportSheet(collectionID: id, name: collection?.name ?? String(localized: "Collection"))
            }
            .confirmationDialog("Overwrite your version?", isPresented: $confirmsRegenerate) {
                Button("Regenerate", role: .destructive) { collections.generateSummary(in: id) }
            } message: {
                Text("You edited the summary. A new version replaces your text.")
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
                Label("View as PDF", systemImage: "doc.richtext")
            }
            .disabled(rendersPDF)
            .help("Shows the overview as it goes into the collection as a PDF")
            Button {
                exporting = true
            } label: {
                Label("Export …", systemImage: "square.and.arrow.up")
            }
            .help("Save the collection with overview and documents as a disk image or ZIP")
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
                Text("Summary")
                    .font(.title3.weight(.semibold))
                if let summary = collection?.summary {
                    OriginBadge(isEdited: summary.isEdited, date: summary.createdAt)
                }
                Spacer(minLength: 8)
                Toggle("Include in Overview", isOn: Binding(
                    get: { collection?.includeSummary ?? true },
                    set: { include in Task { await collections.setIncludeSummary(include, in: id) } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.callout)
            }

            if job?.kind == .summary {
                working("Writing the summary …")
            } else if editingSummary {
                editor(text: $summaryDraft, minHeight: 180, hint: "References like [2] refer to the numbers of the documents below.") {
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
                        "The summary refers to documents that are no longer in the collection ([?]). Regenerate or adjust it.",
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
                        Label("Edit", systemImage: "pencil")
                    }
                    Button {
                        if summary.isEdited { confirmsRegenerate = true } else { collections.generateSummary(in: id) }
                    } label: {
                        Label("Regenerate", systemImage: "arrow.clockwise")
                    }
                    .disabled(job != nil || collections.chatModelProblem != nil)
                }
                .controlSize(.small)
            } else {
                Text("No summary yet. MacCortex writes it from the added documents – with references to the list below.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Create Summary") { collections.generateSummary(in: id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(job != nil || collections.chatModelProblem != nil)
            }
        }
    }

    // MARK: Dokumente

    private var documentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Documents (\(documents.count))")
                    .font(.title3.weight(.semibold))
                Spacer(minLength: 8)
                if let job, job.kind == .descriptions {
                    ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                        .frame(width: 120)
                    Text("\(job.done) of \(job.total)")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Cancel") { collections.cancelTextJob(id) }
                } else if !collections.missingDescriptions.isEmpty {
                    let missing = collections.missingDescriptions.count
                    Button(missing == 1 ? String(localized: "Create Description (1 missing)") : String(localized: "Create Descriptions (\(missing) missing)")) {
                        collections.generateDescriptions(in: id)
                    }
                    .disabled(job != nil || collections.chatModelProblem != nil)
                    .help("Writes 1–2 sentences for each document without a description – your own texts stay unchanged.")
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
            Text(verbatim: "\(number)")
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
                        .help("Show in Preview")
                    if let location = item.location {
                        Text(PassageLocation.displayName(location))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    if item.descriptionEdited {
                        Text("edited")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if editingPath == item.path {
                    editor(text: $descriptionDraft, minHeight: 70, hint: "Leave empty to recreate the description automatically later.") {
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
                    Text("No description yet")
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
            .help("Edit description")
            .accessibilityLabel("Edit description")
            .disabled(editingPath == item.path)
        }
    }

    // MARK: Bausteine

    private func working(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Cancel") { collections.cancelTextJob(id) }
                .buttonStyle(.link)
                .font(.callout)
        }
    }

    private func editor(
        text: Binding<String>, minHeight: CGFloat, hint: LocalizedStringKey,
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
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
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
        Text(isEdited
             ? String(localized: "Edited by you")
             : String(localized: "Created automatically · \(date.formatted(date: .abbreviated, time: .shortened))"))
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(isEdited ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
            .overlay(Capsule().strokeBorder(isEdited ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor.opacity(0.5))))
            .help(isEdited ? String(localized: "You changed this text.") : String(localized: "Created by the local language model – please review."))
    }
}
