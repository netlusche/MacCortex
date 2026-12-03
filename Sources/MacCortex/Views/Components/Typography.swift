import SwiftUI

/// Schriftrollen für Zweittexte – die Größen stehen nur hier, damit sich die Lesbarkeit an einer Stelle abstimmen lässt.
///
/// macOS-Textstile haben feste Größen (body 13 pt, callout 12, subheadline 11, caption/caption2 10).
/// Die Bedienungshilfe „Textgröße“ wirkt nicht auf SwiftUI-Text in MacCortex, `dynamicTypeSize` unter macOS auch nicht.
extension Font {
    /// Erläuterungen und Hinweise unter Einstellungen, in Dialogen und Karten, meist grau.
    static let hint: Font = .callout
    /// Zweitinformationen: Pfade, Anzahlen, Zeitangaben, Quellen.
    static let detail: Font = .callout
    /// Kleine Marken: „wörtlich“, Prozentwerte, Seitenangaben, „neu“.
    static let badge: Font = .subheadline
}
