import SwiftUI

/// „Anderen Film wählen“: TMDb durchsuchen und den richtigen Treffer übernehmen – oder „Keiner davon“.
struct FilmMatchSheet: View {
    @Environment(MediaController.self) private var media
    @Environment(\.dismiss) private var dismiss
    let hit: MediaHit

    @State private var query: String
    @State private var year: String
    @State private var results: [TMDbSearchResult] = []
    @State private var selection: Int?
    @State private var isSearching = false
    @State private var error: String?

    init(hit: MediaHit) {
        self.hit = hit
        // Mit dem Namen aus dem Dateinamen suchen – der ist es, der zugeordnet wird.
        _query = State(initialValue: hit.preferred?.primary.title ?? hit.summary.title)
        _year = State(initialValue: (hit.preferred?.primary.year ?? hit.summary.year).map(String.init) ?? "")
        _selection = State(initialValue: hit.details.tmdbID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose the Right Film")
                .font(.headline)
            Text("Files: \(hit.versions.map { ($0.primary.path as NSString).lastPathComponent }.joined(separator: ", "))")
                .font(.hint)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

            HStack {
                TextField("Title", text: $query)
                    .onSubmit(search)
                TextField("Year", text: $year)
                    .frame(width: 70)
                    .onSubmit(search)
                Button("Search", action: search)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
            }

            Group {
                if isSearching {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                } else if let error {
                    NoticeRow(systemImage: "exclamationmark.triangle", tint: .orange, text: error)
                } else if results.isEmpty {
                    Text("No films found.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    List(results, id: \.id, selection: $selection) { result in
                        TMDbResultRow(result: result)
                            .tag(result.id)
                    }
                    .frame(minHeight: 260)
                }
            }

            HStack {
                Button("None of These", role: .destructive) {
                    Task { await media.correctFilm(itemID: hit.details.id, tmdbID: nil) }
                    dismiss()
                }
                .help("Keeps the film without details from TMDb.")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Use This Film") {
                    if let selection { Task { await media.correctFilm(itemID: hit.details.id, tmdbID: selection) } }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task { search() }
    }

    private func search() {
        let title = query.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        isSearching = true
        error = nil
        Task {
            do {
                results = try await media.searchTMDb(title: title, year: Int(year))
            } catch {
                self.error = error.localizedDescription
            }
            isSearching = false
        }
    }
}

/// Ein TMDb-Treffer: kleines Poster, Titel, Originaltitel, Jahr.
struct TMDbResultRow: View {
    let result: TMDbSearchResult

    var body: some View {
        HStack(spacing: 10) {
            TMDbPoster(path: result.posterPath, width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).fontWeight(.medium)
                Text([result.originalTitle == result.title ? nil : result.originalTitle, result.year.map(String.init)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.detail)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Poster direkt von TMDb (nur in den Dialogen – gespeichert wird es erst beim Übernehmen).
struct TMDbPoster: View {
    let path: String?
    let width: CGFloat

    var body: some View {
        Group {
            if let path, let url = URL(string: "https://image.tmdb.org/t/p/w154" + path) {
                AsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                    Image(systemName: "film").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// „Filme prüfen“: unsichere Zuordnungen bestätigen, ändern oder verwerfen.
struct FilmReviewSheet: View {
    @Environment(MediaController.self) private var media
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [(hit: MediaHit, guess: TMDbMovie?)] = []
    @State private var isLoading = true
    @State private var matching: MediaHit?
    /// Entscheidungen, die gerade gespeichert werden (Zeile ist schon ausgeblendet).
    @State private var saving = 0
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Check Films")
                .font(.headline)
            Text("For these films TMDb found no clear match. Confirm the suggestion, choose another film or keep the film without details.")
                .font(.hint)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if isLoading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else if entries.isEmpty {
                Text("All films are checked.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                List(entries, id: \.hit.details.id) { entry in
                    reviewRow(entry)
                }
                .frame(minHeight: 340)
            }

            if let failure {
                NoticeRow(systemImage: "exclamationmark.triangle", tint: .orange, text: failure) {
                    Button("Show Again") {
                        self.failure = nil
                        Task { await reload() }
                    }
                }
            }

            HStack {
                if saving > 0 {
                    ProgressView().controlSize(.small)
                    Text("Saving …")
                        .font(.hint)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .task { await reload() }
        .sheet(item: Binding(get: { matching.map(MatchTarget.init) }, set: { if $0 == nil { matching = nil } })) { target in
            FilmMatchSheet(hit: target.hit)
                .onDisappear { Task { await reload() } }
        }
    }

    private func reviewRow(_ entry: (hit: MediaHit, guess: TMDbMovie?)) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.hit.preferred?.primary.title ?? entry.hit.summary.title).fontWeight(.medium)
                Text((entry.hit.preferred?.primary.path as NSString?)?.lastPathComponent ?? "")
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let guess = entry.guess {
                TMDbPoster(path: guess.posterPath, width: 28)
                Text(verbatim: "\(guess.title)\(guess.year.map { " (\($0))" } ?? "")")
                    .font(.detail)
                    .frame(width: 180, alignment: .leading)
                    .lineLimit(2)
                Button {
                    decide(entry.hit.details.id, tmdbID: guess.id)
                } label: { Image(systemName: "checkmark") }
                .help("Use This Film")
            }
            Button {
                matching = entry.hit
            } label: { Image(systemName: "magnifyingglass") }
            .help("Choose Another Film …")
            Button {
                decide(entry.hit.details.id, tmdbID: nil)
            } label: { Image(systemName: "xmark") }
            .help("None of These")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }

    /// Übernehmen (`tmdbID`) bzw. „Keiner davon“ (`nil`): Die Zeile verschwindet sofort, gespeichert wird
    /// im Hintergrund. Schlägt es fehl, steht der Fehler im Dialog.
    private func decide(_ itemID: Int64, tmdbID: Int?) {
        withAnimation { entries.removeAll { $0.hit.details.id == itemID } }
        saving += 1
        Task {
            if let error = await media.correctFilm(itemID: itemID, tmdbID: tmdbID) { failure = error }
            saving -= 1
        }
    }

    private func reload() async {
        entries = await media.filmsToReview()
        isLoading = false
    }

    private struct MatchTarget: Identifiable {
        let hit: MediaHit
        var id: Int64 { hit.details.id }
    }
}
