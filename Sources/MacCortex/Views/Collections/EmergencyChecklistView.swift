import SwiftUI

/// Checkliste einer Notfallmappe: je Kategorie, was schon in der Mappe ist und was noch zu prüfen bleibt.
struct EmergencyChecklistView: View {
    let id: Int64
    /// Öffnet die Dokumente einer Kategorie.
    let onOpen: (_ category: String, _ tab: CollectionItemStatus) -> Void
    let onEditCategories: () -> Void

    @Environment(CollectionsController.self) private var collections
    /// Aufgeklappte Hauptkategorien – anfangs alle zu, damit die Liste kurz bleibt.
    @State private var expanded: Set<String> = []

    private var categories: [EmergencyCategory] { collections.categories }
    private var topLevel: [EmergencyCategory] { categories.topLevel }
    /// Platz links für den Aufklapp-Pfeil – nur, wenn es überhaupt Unterkategorien gibt.
    private var gutter: CGFloat { categories.contains(where: \.isSubcategory) ? 28 : 12 }

    /// Hauptkategorien mit Dokumenten (in ihr selbst oder einer Unterkategorie).
    private var coveredCount: Int {
        topLevel.filter { $0.isApplicable && !collections.items(.accepted, category: $0.key).isEmpty }.count
    }

    private var applicableCount: Int { topLevel.filter(\.isApplicable).count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                VStack(spacing: 0) {
                    ForEach(topLevel) { category in
                        row(category)
                        if expanded.contains(category.key) {
                            ForEach(categories.children(of: category.key)) { child in
                                Divider()
                                    .padding(.leading, gutter + 40)
                                row(child)
                            }
                        }
                        if category.id != topLevel.last?.id {
                            Divider()
                                .padding(.leading, gutter + 40)
                        }
                    }
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))

                Label(
                    "The categories are a suggestion, not legal advice. You decide what matters to you under “Edit Categories”.",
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
                Text("\(coveredCount) of \(applicableCount) categories with documents")
                    .font(.headline)
                HStack(spacing: 8) {
                    if collections.isSearching(id) {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(statusText)
                        .foregroundStyle(.secondary)
                    if collections.isSearching(id) {
                        Button("Cancel") { collections.cancelRefresh(id) }
                            .buttonStyle(.link)
                            .help("Cancel the search – suggestions found so far remain")
                    }
                }
                .font(.callout)
                SearchScopeHint(folders: collections.searchFolders)
                    .font(.callout)
            }
            Spacer(minLength: 12)
            Button("Edit Categories …", action: onEditCategories)
                .fixedSize()
            Button {
                collections.refresh(id)
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .fixedSize()
            .help("Search all categories for new matching documents")
            .disabled(collections.isSearching(id))
        }
    }

    private var statusText: String {
        if collections.isSearching(id) {
            if let progress = collections.searchProgress[id], progress.total > 0 {
                return String(localized: "Searching categories … \(min(progress.done + 1, progress.total)) of \(progress.total)")
            }
            return String(localized: "Searching for matching documents …")
        }
        if case .failed(let message) = collections.activity(for: id) { return message }
        let open = collections.items(.suggested).count
        return switch open {
        case 0: String(localized: "No open suggestions.")
        case 1: String(localized: "1 suggestion is waiting for your review.")
        default: String(localized: "\(open) suggestions are waiting for your review.")
        }
    }

    // MARK: Zeile

    /// Zeile einer Haupt- oder Unterkategorie. Hauptkategorien mit Unterkategorien zeigen links einen
    /// Pfeil zum Aufklappen und fassen den Stand ihrer Unterkategorien zusammen.
    private func row(_ category: EmergencyCategory) -> some View {
        let children = category.isSubcategory ? [] : categories.children(of: category.key)
        let isActive = categories.isActive(category)
        let accepted = collections.items(.accepted, category: category.key).count
        let suggested = collections.items(.suggested, category: category.key).count
        let newCount = collections.items(.suggested, category: category.key).filter(\.isNew).count
        let open = { onOpen(category.key, suggested > 0 || accepted == 0 ? .suggested : .accepted) }

        return HStack(spacing: 0) {
            disclosure(category, hasChildren: !children.isEmpty)
            // Echter Knopf (nicht nur Tipp-Geste), damit auch VoiceOver und Tastatur die Kategorie öffnen.
            Button(action: open) {
                rowContent(
                    category, children: children, isActive: isActive,
                    accepted: accepted, suggested: suggested, newCount: newCount
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("View Documents", action: open)
                Divider()
                if category.isApplicable {
                    Button("Doesn’t Apply") {
                        Task { await collections.setApplicable(false, category: category.key, in: id) }
                    }
                } else {
                    Button("Applies – Search") {
                        Task { await collections.setApplicable(true, category: category.key, in: id) }
                    }
                }
                Button("Edit Categories …", action: onEditCategories)
            }
            .accessibilityHint("Opens the documents of this category")
            .help("View the documents of this category")
        }
    }

    /// Pfeil zum Auf- und Zuklappen – bei Zeilen ohne Unterkategorien nur Platzhalter, damit alles bündig bleibt.
    @ViewBuilder
    private func disclosure(_ category: EmergencyCategory, hasChildren: Bool) -> some View {
        if hasChildren {
            let isExpanded = expanded.contains(category.key)
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isExpanded { expanded.remove(category.key) } else { expanded.insert(category.key) }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)
            .help(isExpanded ? String(localized: "Collapse subcategories") : String(localized: "Show subcategories"))
            .accessibilityLabel(isExpanded
                ? String(localized: "Collapse “\(category.title)”")
                : String(localized: "Show subcategories of “\(category.title)”"))
        } else {
            Color.clear.frame(width: gutter, height: 1)
        }
    }

    private func rowContent(
        _ category: EmergencyCategory, children: [EmergencyCategory], isActive: Bool,
        accepted: Int, suggested: Int, newCount: Int
    ) -> some View {
        HStack(spacing: 12) {
            if category.isSubcategory {
                // Unterkategorien ohne eigenes Symbol, eingerückt unter der Hauptkategorie.
                Color.clear.frame(width: 28, height: 1)
            } else {
                Image(systemName: category.symbol)
                    .font(.title3)
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    .frame(width: 28)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(category.title)
                        .font(category.isSubcategory ? .body : .body.weight(.medium))
                        .foregroundStyle(isActive ? .primary : .secondary)
                    if newCount > 0 {
                        NewBadge(text: newCount == 1 ? String(localized: "1 new") : String(localized: "\(newCount) new"))
                    }
                }
                Text(details(category, children: children, isActive: isActive, accepted: accepted, suggested: suggested))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help(category.searchFolders.isEmpty
                          ? String(localized: "View the documents of this category")
                          : String(localized: "Own search scope: \(category.searchFolders.map(CollectionFolders.displayPath).joined(separator: ", "))"))
            }

            Spacer(minLength: 8)

            statusIcon(children: children, isActive: isActive, accepted: accepted, suggested: suggested)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.leading, 0)
        .padding(.trailing, 12)
        .padding(.vertical, category.isSubcategory ? 7 : 10)
        .contentShape(Rectangle())
    }

    /// Aktive Unterkategorien mit Dokumenten in der Mappe.
    private func coveredChildren(_ children: [EmergencyCategory]) -> (covered: Int, total: Int) {
        let active = children.filter { categories.isActive($0) }
        let covered = active.filter { !collections.items(.accepted, category: $0.key).isEmpty }.count
        return (covered, active.count)
    }

    private func details(
        _ category: EmergencyCategory, children: [EmergencyCategory], isActive: Bool, accepted: Int, suggested: Int
    ) -> String {
        guard isActive else {
            let reason = category.isApplicable ? String(localized: "Parent category doesn’t apply") : String(localized: "Doesn’t apply")
            return accepted > 0 ? reason + " · " + documentsInCollection(accepted) : reason
        }
        var parts: [String] = []
        let (covered, total) = coveredChildren(children)
        if total > 0 { parts.append(String(localized: "\(covered) of \(total) subcategories")) }
        if accepted > 0 { parts.append(documentsInCollection(accepted)) }
        if suggested > 0 { parts.append(suggested == 1 ? String(localized: "1 suggestion") : String(localized: "\(suggested) suggestions")) }
        if accepted == 0, suggested == 0 {
            parts.append(collections.isSearching(id) ? String(localized: "Searching …") : String(localized: "Nothing found yet"))
        }
        if !category.searchFolders.isEmpty {
            parts.append(String(localized: "only in: \(category.searchFolders.map(CollectionFolders.displayName).joined(separator: ", "))"))
        }
        return parts.joined(separator: " · ")
    }

    private func documentsInCollection(_ count: Int) -> String {
        count == 1 ? String(localized: "1 document in the collection") : String(localized: "\(count) documents in the collection")
    }

    /// Hauptkategorie mit Unterkategorien: voll grün, wenn jede aktive Unterkategorie Dokumente hat; halb, wenn ein Teil.
    @ViewBuilder
    private func statusIcon(children: [EmergencyCategory], isActive: Bool, accepted: Int, suggested: Int) -> some View {
        let (covered, total) = coveredChildren(children)
        if !isActive {
            Image(systemName: "minus.circle")
                .foregroundStyle(.tertiary)
                .help("Doesn’t apply")
        } else if accepted > 0, total > 0, covered < total {
            Image(systemName: "circle.lefthalf.filled")
                .foregroundStyle(.green)
                .help("\(covered) of \(total) subcategories with documents")
        } else if accepted > 0 {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help("Documents in the collection")
        } else if suggested > 0 {
            Image(systemName: "circle.dashed")
                .foregroundStyle(.orange)
                .help("Review suggestions")
        } else {
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
                .help("Nothing found yet")
        }
    }
}
