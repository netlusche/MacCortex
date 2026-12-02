import AppKit
import PDFKit
import SwiftUI

/// Ein erzeugtes Übersichts-PDF zum Ansehen.
struct OverviewPDF: Identifiable, Equatable {
    let url: URL
    var id: URL { url }
}

/// Zeigt die Übersicht als PDF – so, wie sie später im Paket liegt.
struct OverviewPDFSheet: View {
    let pdf: OverviewPDF

    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Übersicht als PDF")
                        .font(.headline)
                    if let document {
                        Text(document.pageCount == 1 ? "1 Seite · A4" : "\(document.pageCount) Seiten · A4")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                Button {
                    openInPreview()
                } label: {
                    Label("In Vorschau öffnen", systemImage: "arrow.up.forward.app")
                }
                .help("Zum Drucken oder Sichern in der App „Vorschau“ öffnen")
                Button("Fertig") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if let document {
                PDFDocumentView(document: document)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 600, idealHeight: 880)
        .task(id: pdf.url) {
            document = PDFDocument(url: pdf.url)
        }
    }

    private func openInPreview() {
        let workspace = NSWorkspace.shared
        if let preview = workspace.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            workspace.open([pdf.url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else {
            workspace.open(pdf.url)
        }
    }
}

private struct PDFDocumentView: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .underPageBackgroundColor
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
