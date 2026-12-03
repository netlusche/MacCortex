import AppKit
import WebKit

/// Druckt HTML über einen unsichtbaren WKWebView als mehrseitiges A4-PDF.
///
/// Links sind im PDF nicht anklickbar (Einschränkung des Druckwegs) – dafür gibt es die HTML-Fassung.
@MainActor
final class OverviewPDFRenderer: NSObject, WKNavigationDelegate {
    enum RenderError: LocalizedError {
        case loadFailed(String)
        case printFailed

        var errorDescription: String? {
            switch self {
            case .loadFailed(let message): String(localized: "The overview could not be prepared: \(message)")
            case .printFailed: String(localized: "The PDF could not be created.")
            }
        }
    }

    /// A4 in Punkt.
    static let paperSize = NSSize(width: 595.28, height: 841.89)
    static let margin: CGFloat = 48

    private let webView: WKWebView
    private let window: NSWindow
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var printContinuation: CheckedContinuation<Bool, Never>?

    private override init() {
        let width = Self.paperSize.width - 2 * Self.margin
        let frame = NSRect(x: 0, y: 0, width: width, height: Self.paperSize.height)
        webView = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
        // Unsichtbares Fenster: Der Druck eines WKWebView braucht eine Fensterhierarchie.
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.contentView = webView
        super.init()
        webView.navigationDelegate = self
    }

    /// Schreibt `html` als PDF nach `url` (eine vorhandene Datei wird ersetzt).
    static func render(html: String, to url: URL) async throws {
        let renderer = OverviewPDFRenderer()
        defer { renderer.window.close() }
        try await renderer.load(html)
        try? FileManager.default.removeItem(at: url)
        guard await renderer.print(to: url), FileManager.default.fileExists(atPath: url.path) else {
            throw RenderError.printFailed
        }
    }

    private func load(_ html: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            loadContinuation = continuation
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    private func print(to url: URL) async -> Bool {
        let info = NSPrintInfo()
        info.paperSize = Self.paperSize
        info.orientation = .portrait
        info.topMargin = Self.margin
        info.bottomMargin = Self.margin
        info.leftMargin = Self.margin
        info.rightMargin = Self.margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url

        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        // Ohne festen Rahmen druckt WebKit eine leere Seite.
        operation.view?.frame = webView.bounds

        return await withCheckedContinuation { continuation in
            printContinuation = continuation
            operation.runModal(
                for: window, delegate: self,
                didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil
            )
        }
    }

    /// AppKit meldet das Ende ohne sichtbares Fenster auf einem eigenen Thread – zurück auf den Main Actor.
    @objc nonisolated private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        Task { @MainActor [self] in
            printContinuation?.resume(returning: success)
            printContinuation = nil
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: RenderError.loadFailed(error.localizedDescription))
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: RenderError.loadFailed(error.localizedDescription))
        loadContinuation = nil
    }
}
