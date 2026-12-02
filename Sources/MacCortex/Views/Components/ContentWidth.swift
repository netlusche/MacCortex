import CoreGraphics

/// Größte Breite der Inhaltsspalte – in großen Fenstern steht sie zentriert, damit Zeilen und Knöpfe beieinander bleiben.
enum ContentWidth {
    /// Lesebereiche: Übersicht, Chat, Mappenliste, Mappen-Übersicht.
    static let reading: CGFloat = 760
    /// Listen mit Vorschau daneben: Suche, Dokumente einer Mappe.
    static let list: CGFloat = 960
}
