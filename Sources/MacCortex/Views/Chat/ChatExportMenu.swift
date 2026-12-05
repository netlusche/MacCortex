import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// „Als Markdown exportieren …“ und „Als PDF exportieren …“ – für die Chat-Leiste und den Verlauf.
struct ChatExportMenuItems: View {
    @Environment(ChatController.self) private var chat
    let chatID: UUID

    var body: some View {
        Button("Export as Markdown …") { export(.markdown) }
        Button("Export as PDF …") { export(.pdf) }
    }

    private func export(_ format: ChatExportFormat) {
        Task {
            guard let document = await chat.exportDocument(for: chatID) else { return }
            let panel = NSSavePanel()
            panel.title = String(localized: "Export Chat")
            panel.nameFieldStringValue = ChatExportRenderer.suggestedFileName(document, format: format)
            panel.allowedContentTypes = [format == .pdf ? .pdf : UTType(filenameExtension: "md") ?? .plainText]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            await chat.export(document, as: format, to: url)
        }
    }
}
