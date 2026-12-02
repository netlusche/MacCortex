import SwiftUI

/// Checkliste einer Notfallmappe: je Kategorie, was schon in der Mappe ist und was noch zu prüfen bleibt.
struct EmergencyChecklistView: View {
    let id: Int64
    /// Öffnet die Dokumente einer Kategorie.
    let onOpen: (_ category: String, _ tab: CollectionItemStatus) -> Void
    let onEditCategories: () -> Void

    @Environment(CollectionsController.self) private var collections

    private var categories: [EmergencyCategory] { collections.categories }

    private var coveredCount: Int {
        categories.filter { $0.isApplicable && !collections.items(.accepted, category: $0.key).isEmpty }.count
    }

    private var applicableCount: Int { categories.filter(\.isApplicable).count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                VStack(spacing: 0) {
                    ForEach(categories) { category in
                        row(category)
                        if category.id != categories.last?.id {
                            Divider()
                                .padding(.leading, 52)
                        }
                    }
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))

                Label(
                    "Die Kategorien sind ein Vorschlag, keine Rechtsberatung. Was für dich zählt, legst du unter „Kategorien bearbeiten“ fest.",
                    systemImage: "info.circle"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: ContentWidth.reading, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(coveredCount) von \(applicableCount) Kategorien mit Dokumenten")
                    .font(.headline)
                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Kategorien bearbeiten …", action: onEditCategories)
                .fixedSize()
            Button {
                collections.refresh(id)
            } label: {
                Label("Aktualisieren", systemImage: "arrow.clockwise")
            }
            .fixedSize()
            .help("In allen Kategorien nach neuen passenden Dokumenten suchen")
            .disabled(collections.isSearching(id))
        }
    }

    private var statusText: String {
        if collections.isSearching(id) {
            if let progress = collections.searchProgress[id], progress.total > 0 {
                return "Durchsuche Kategorien … \(min(progress.done + 1, progress.total)) von \(progress.total)"
            }
            return "Suche passende Dokumente …"
        }
        if case .failed(let message) = collections.activity(for: id) { return message }
        let open = collections.items(.suggested).count
        return switch open {
        case 0: "Keine offenen Vorschläge."
        case 1: "1 Vorschlag wartet auf deine Prüfung."
        default: "\(open) Vorschläge warten auf deine Prüfung."
        }
    }

    // MARK: Zeile

    private func row(_ category: EmergencyCategory) -> some View {
        let accepted = collections.items(.accepted, category: category.key).count
        let suggested = collections.items(.suggested, category: category.key).count
        let newCount = collections.items(.suggested, category: category.key).filter(\.isNew).count
        let open = { onOpen(category.key, suggested > 0 || accepted == 0 ? .suggested : .accepted) }

        // Echter Knopf (nicht nur Tipp-Geste), damit auch VoiceOver und Tastatur die Kategorie öffnen.
        return Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: category.symbol)
                    .font(.title3)
                    .foregroundStyle(category.isApplicable ? Color.accentColor : .secondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(category.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(category.isApplicable ? .primary : .secondary)
                        if newCount > 0 {
                            NewBadge(text: newCount == 1 ? "1 neu" : "\(newCount) neu")
                        }
                    }
                    Text(details(category, accepted: accepted, suggested: suggested))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                statusIcon(category, accepted: accepted, suggested: suggested)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Dokumente ansehen", action: open)
            Divider()
            if category.isApplicable {
                Button("Trifft nicht zu") {
                    Task { await collections.setApplicable(false, category: category.key, in: id) }
                }
            } else {
                Button("Trifft zu – durchsuchen") {
                    Task { await collections.setApplicable(true, category: category.key, in: id) }
                }
            }
            Button("Kategorien bearbeiten …", action: onEditCategories)
        }
        .accessibilityHint("Öffnet die Dokumente dieser Kategorie")
        .help("Dokumente dieser Kategorie ansehen")
    }

    private func details(_ category: EmergencyCategory, accepted: Int, suggested: Int) -> String {
        guard category.isApplicable else {
            return accepted > 0 ? "Trifft nicht zu · \(documents(accepted)) in der Mappe" : "Trifft nicht zu"
        }
        var parts: [String] = []
        if accepted > 0 { parts.append("\(documents(accepted)) in der Mappe") }
        if suggested > 0 { parts.append(suggested == 1 ? "1 Vorschlag" : "\(suggested) Vorschläge") }
        if parts.isEmpty {
            return collections.isSearching(id) ? "Wird durchsucht …" : "Noch nichts gefunden"
        }
        return parts.joined(separator: " · ")
    }

    private func documents(_ count: Int) -> String {
        count == 1 ? "1 Dokument" : "\(count) Dokumente"
    }

    @ViewBuilder
    private func statusIcon(_ category: EmergencyCategory, accepted: Int, suggested: Int) -> some View {
        if !category.isApplicable {
            Image(systemName: "minus.circle")
                .foregroundStyle(.tertiary)
                .help("Trifft nicht zu")
        } else if accepted > 0 {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help("Dokumente in der Mappe")
        } else if suggested > 0 {
            Image(systemName: "circle.dashed")
                .foregroundStyle(.orange)
                .help("Vorschläge prüfen")
        } else {
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
                .help("Noch nichts gefunden")
        }
    }
}
