import AppKit
import SwiftUI

struct ChatTurnView: View {
    @Environment(ChatController.self) private var chat
    @Environment(MediaController.self) private var media
    let turn: ChatTurn

    var body: some View {
        switch turn.role {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(turn.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        case .assistant:
            assistant
        }
    }

    private var assistant: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "brain")
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 10) {
                status
                if !turn.text.isEmpty {
                    // Ohne Quellen: fester Hinweis in der aktuellen Sprache (auch für ältere Chats).
                    Text(turn.state == .noSources
                         ? AttributedString(ChatPrompt.noSourcesAnswer(in: chat.scope(answeredBy: turn.id)))
                         : renderedAnswer)
                        .textSelection(.enabled)
                        .foregroundStyle(turn.state == .noSources ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.openURL, OpenURLAction { url in
                            chat.handleSourceLink(url, in: turn.id) ? .handled : .systemAction
                        })
                }
                if case .failed(let message) = turn.state {
                    NoticeRow(systemImage: "exclamationmark.triangle", tint: .orange, text: message)
                }
                if turn.state == .stopped {
                    Text("Stopped")
                        .font(.detail)
                        .foregroundStyle(.secondary)
                }
                if turn.state != .retrieving {
                    // Ordner nur, wenn die Antwort sie nennt – sonst bleibt alles wie bei einer normalen Frage.
                    let citedFolders = ChatPrompt.citedFolders(in: turn.text)
                    let folders = turn.sources.filter { $0.isFolder && citedFolders.contains($0.number) }
                    if !folders.isEmpty {
                        FolderList(folders: folders)
                    }
                    let files = turn.sources.filter { !$0.isFolder }
                    if let music = turn.music, !files.isEmpty, music.request.wantsSongs == true {
                        // Songfrage: die empfohlenen Songs, einzeln abspielbar – sonst die Alben.
                        MusicSongSection(
                            turnID: turn.id, text: turn.text, isFinal: !turn.isInProgress, sources: files,
                            matchCount: music.matchCount
                        )
                    } else if let music = turn.music, !files.isEmpty {
                        // Musik-Antwort: die empfohlenen Alben – ohne Zitat die passenden –, mit Cover und ▶︎.
                        MusicSourceList(
                            turnID: turn.id,
                            selection: MusicSourceSelection(
                                sources: files, cited: ChatPrompt.citedNumbersInOrder(in: turn.text),
                                isFinal: !turn.isInProgress
                            ),
                            offeredCount: files.count, matchCount: music.matchCount,
                            canSave: !turn.isInProgress
                        )
                    } else if let film = turn.film, !files.isEmpty {
                        // Film-Antwort: die empfohlenen Filme – ohne Zitat die passenden –, mit Poster und ▶︎.
                        MusicSourceList(
                            turnID: turn.id,
                            selection: MusicSourceSelection(
                                sources: files, cited: ChatPrompt.citedNumbersInOrder(in: turn.text),
                                isFinal: !turn.isInProgress
                            ),
                            offeredCount: files.count, matchCount: film.matchCount,
                            canSave: !turn.isInProgress, kind: .film
                        )
                    } else if !files.isEmpty {
                        SourceList(
                            turnID: turn.id, sources: files, cited: ChatPrompt.citedNumbers(in: turn.text),
                            isFinal: !turn.isInProgress, isFollowUp: turn.isFollowUp
                        )
                    }
                    // „Welche Krimis habe ich?“ – Bücher oder Filme? Die Antwort kam aus den Dokumenten.
                    if hasFilmLibrary, chat.offersFilmSearch(for: turn) {
                        Button {
                            chat.askAsFilmQuestion(answeredBy: turn.id)
                        } label: {
                            Label("Search Your Films Instead", systemImage: "film")
                                .font(.detail)
                        }
                        .buttonStyle(.borderless)
                        .disabled(chat.isResponding)
                        .help("Ask this question again, this time about the films in your collection.")
                    }
                }
            }
            Spacer(minLength: 40)
        }
    }

    private var hasFilmLibrary: Bool {
        media.libraries.contains { $0.library.kind == .films }
    }

    @ViewBuilder
    private var status: some View {
        switch turn.state {
        case .retrieving:
            Label(
                turn.isFilmSearch ? "Searching your films …"
                    : turn.isMusicSearch ? "Searching your music collection …"
                    : turn.isFolderSearch ? "Searching for matching passages and folders …" : "Searching for matching passages …",
                systemImage: turn.isFilmSearch ? "film.stack" : turn.isMusicSearch ? "music.note.list" : "magnifyingglass"
            )
                .font(.hint)
                .foregroundStyle(.secondary)
        case .generating where turn.text.isEmpty:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(turn.film != nil
                     ? "Choosing from \(turn.sources.count) films …"
                     : turn.music != nil
                     ? "Choosing from \(turn.sources.count) albums …"
                     : "Writing answer from \(turn.sources.count) sources …")
                    .font(.hint)
                    .foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }

    /// Markdown (inline) mit klickbaren Quellenverweisen; während des Streamings mit Schreibmarke.
    private var renderedAnswer: AttributedString {
        let valid = Set(turn.sources.filter { !$0.isFolder }.map(\.number))
        let validFolders = Set(turn.sources.filter(\.isFolder).map(\.number))
        var markdown = ChatPrompt.linkifiedMarkdown(
            ChatPrompt.displayMarkdown(turn.text), validNumbers: valid, validFolders: validFolders, turnID: turn.id
        )
        if turn.state == .generating { markdown += " ▍" }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(turn.text)
    }
}

private struct SourceList: View {
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool
    var isFollowUp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Sources")
                    .font(.detail.weight(.semibold))
                if isFollowUp {
                    Text("· with reference to the previous question")
                        .font(.detail)
                        .help("This question was searched together with the previous one, and the sources of the previous answer come first.")
                }
            }
            .foregroundStyle(.secondary)
            ForEach(groups, id: \.path) { group in
                // Alben und Filme mit Cover bzw. Poster und ▶︎ – statt Dateiname und Pfad.
                if media.isMediaProfile(group.path) {
                    MediaSourceGroup(turnID: turnID, sources: group.sources, cited: cited, isFinal: isFinal)
                } else {
                    SourceFileGroup(turnID: turnID, sources: group.sources, cited: cited, isFinal: isFinal)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Quellen nach Datei, in der Reihenfolge ihrer besten Quelle.
    private var groups: [(path: String, sources: [ChatSource])] {
        var order: [String] = []
        var byPath: [String: [ChatSource]] = [:]
        for source in sources {
            if byPath[source.path] == nil { order.append(source.path) }
            byPath[source.path, default: []].append(source)
        }
        return order.map { ($0, byPath[$0] ?? []) }
    }
}

/// Die Ordner, die die Antwort nennt – ein Klick öffnet sie im Finder.
private struct FolderList: View {
    let folders: [ChatSource]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Folders")
                .font(.detail.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(folders) { folder in
                FolderRow(source: folder)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct FolderRow: View {
    @Environment(ChatController.self) private var chat
    let source: ChatSource

    private var exists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    var body: some View {
        Button {
            chat.openFolder(source)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "[O\(source.number)]")
                    .font(.badge.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                Image(nsImage: NSWorkspace.shared.icon(forFile: source.path))
                    .resizable()
                    .frame(width: 14, height: 14)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.fileName)
                        .font(.detail.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(chat.roots.displayPath(ofFolder: (source.path as NSString).deletingLastPathComponent))
                        .font(.badge)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let info = source.folder {
                    Group {
                        if info.fileCount == 1 {
                            Text(info.matchCount > 0 ? "1 of 1 file" : "1 file")
                        } else if info.matchCount > 0 {
                            Text("\(info.matchCount) of \(info.fileCount) files")
                        } else {
                            Text("\(info.fileCount) files")
                        }
                    }
                    .font(.badge)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!exists)
        .help(source.folder.map { $0.examples.isEmpty ? "" : $0.examples.joined(separator: "\n") } ?? "")
        .contextMenu {
            Button("Ask Only Here") { chat.askOnlyIn(source) }
                .disabled(!exists)
            Divider()
            Button("Open in Finder") { chat.openFolder(source) }
            Button("Reveal in Finder") { chat.revealSource(source) }
        }
    }
}

/// Eine Datei mit ihren Fundstellen als Plaketten.
private struct SourceFileGroup: View {
    @Environment(ChatController.self) private var chat
    @Environment(SearchController.self) private var search
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool

    @State private var showLocations = false

    private var first: ChatSource { sources[0] }
    private var anyCited: Bool { sources.contains { cited.contains($0.number) } }
    private var otherLocations: [String] { first.otherLocations ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                chat.showPreview(first, in: turnID)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                        .resizable()
                        .frame(width: 14, height: 14)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(first.fileName)
                            .font(.detail.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(chat.displayFolder(of: first))
                            .font(.badge)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        // Nur über den Namen dazugekommen – der Inhalt ist nicht gelesen.
                        if let status = first.unsearchedContent {
                            Text(NameOnlyNote.text(for: status))
                                .font(.badge)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show in Preview")
            .opacity(isFinal && !anyCited ? 0.55 : 1)

            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(sources) { source in
                    SourceChip(turnID: turnID, source: source, isCited: cited.contains(source.number), isFinal: isFinal)
                }
            }
            .padding(.leading, 20)

            // Identische Kopien an anderen Orten – aufklappbar, wie in der Suche.
            if !otherLocations.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showLocations.toggle() }
                } label: {
                    Label(CopyLocationList.title(count: otherLocations.count),
                          systemImage: showLocations ? "chevron.down" : "chevron.right")
                        .font(.badge)
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.leading, 20)

                if showLocations {
                    CopyLocationList(paths: otherLocations)
                        .padding(.leading, 34)
                        .transition(.opacity)
                }
            }
        }
        .contextMenu {
            Button("Show in Preview") { chat.showPreview(first, in: turnID) }
            Button("Open") { chat.openSource(first) }
            Button("Reveal in Finder") { chat.revealSource(first) }
            Button("Similar Documents") {
                search.showSimilar(to: first.path)
                coordinator.show(.search)
            }
            .disabled(first.unsearchedContent != nil)
            // Alben und Filme gehören nicht in Mappen – dann auch kein Trennstrich.
            if !media.isMediaProfile(first.path), first.unsearchedContent == nil {
                Divider()
                AddToCollectionMenu(
                    document: CollectionDocument(path: first.path, location: first.location, passage: first.text),
                    origin: .chat
                )
            }
        }
    }
}

/// Album oder Film unter den Quellen einer Antwort: Cover bzw. Poster, Titel, Angaben, ▶︎ – darunter die Fundstellen.
private struct MediaSourceGroup: View {
    @Environment(ChatController.self) private var chat
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool
    @State private var hit: MediaHit?

    private static let artworkSize: CGFloat = 32

    private var first: ChatSource { sources[0] }
    private var anyCited: Bool { sources.contains { cited.contains($0.number) } }
    /// Steckbrief eines Films ist die Filmdatei, der eines Albums der Ordner.
    private var kind: MediaItemKind { hit?.kind ?? (MediaNaming.isVideo(first.url) ? .film : .album) }

    private var playLabel: LocalizedStringKey { kind == .film ? "Play Film" : "Play Album" }

    /// Bis der Eintrag geladen ist: der Dateiname ohne Endung bzw. der Albumordner.
    private var title: String {
        if let hit { return hit.summary.title }
        return kind == .film ? first.url.deletingPathExtension().lastPathComponent : first.fileName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    chat.showPreview(first, in: turnID)
                } label: {
                    HStack(spacing: 8) {
                        ChatMusicArtwork(source: first, hit: hit, kind: kind, size: Self.artworkSize)
                            .frame(width: Self.artworkSize)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                                .font(.detail.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let hit {
                                Text(MediaHitText.facts(hit))
                                    .font(.badge)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show in Preview")

                Button {
                    if let hit { MediaPlayer.play(hit) }
                } label: {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.borderless)
                .disabled(hit?.playableVersion == nil)
                .help(playLabel)
            }
            .opacity(isFinal && !anyCited ? 0.55 : 1)

            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(sources) { source in
                    SourceChip(turnID: turnID, source: source, isCited: cited.contains(source.number), isFinal: isFinal)
                }
            }
            .padding(.leading, Self.artworkSize + 8)
        }
        .contextMenu {
            Button("Show in Preview") { chat.showPreview(first, in: turnID) }
            Button(playLabel) { if let hit { MediaPlayer.play(hit) } }
                .disabled(hit?.playableVersion == nil)
            Button("Reveal in Finder") { chat.revealSource(first) }
            Divider()
            AddToMediaCollectionMenu.item(hit, kind: kind)
        }
        .task(id: first.path) {
            hit = await media.hit(forPath: first.path)
        }
    }
}

private struct SourceChip: View {
    @Environment(ChatController.self) private var chat
    let turnID: ChatTurn.ID
    let source: ChatSource
    let isCited: Bool
    let isFinal: Bool

    var body: some View {
        Button {
            chat.showPreview(source, in: turnID)
        } label: {
            HStack(spacing: 3) {
                Text("[\(source.number)]")
                    .monospacedDigit()
                    .fontWeight(.semibold)
                if let location = source.location {
                    Text(PassageLocation.displayName(location))
                        .lineLimit(1)
                }
            }
            .font(.badge)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(isCited ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.quaternary))
            )
            .foregroundStyle(isCited ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: isPreviewed ? 1 : 0))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isFinal && !isCited && !isPreviewed ? 0.6 : 1)
        .help(String(source.text.prefix(300)))
    }

    private var isPreviewed: Bool {
        chat.isPreviewVisible && chat.previewedSource == .init(turnID: turnID, number: source.number)
    }
}

// MARK: Musik-Antworten

/// Die empfohlenen Alben einer Musik-Antwort – in der Reihenfolge, in der die Antwort sie nennt.
private struct MusicSourceList: View {
    let turnID: ChatTurn.ID
    let selection: MusicSourceSelection
    /// So viele passende Alben lagen dem Modell vor (höchstens 250).
    let offeredCount: Int
    let matchCount: Int
    /// „Als Playlist speichern“ anbieten – erst, wenn die Antwort fertig ist.
    let canSave: Bool
    /// Alben oder Filme.
    var kind: MediaItemKind = .album
    @State private var expanded = false

    var body: some View {
        if !selection.albums.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                MediaListHeader(
                    title: "From Your Collection", summary: summary,
                    help: kind == .film
                        ? String(localized: "These films were offered to the model: \(offeredCount) of \(matchCount) films in your collection that match the question.")
                        : String(localized: "These albums were offered to the model: \(offeredCount) of \(matchCount) albums in your collection that match the question.")
                ) {
                    // Nur genannte Alben, nicht ganze Bestandslisten.
                    if canSave, kind == .album, selection.isCited, selection.albums.count <= MusicPlaylistBuilder.maxAlbums {
                        SaveAsPlaylistButton(
                            turnID: turnID, content: .albums(selection.albums.map(\.number)), sources: selection.albums
                        )
                    }
                    // Filme: die genannten – bei einer Auflistung ohne Zitat alle gezeigten.
                    if canSave, kind == .film, selection.albums.count <= FilmCollectionBuilder.maxFilms {
                        SaveAsFilmCollectionButton(turnID: turnID, sources: selection.albums)
                    }
                }
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(selection.shown(expanded: expanded)) { source in
                        MusicSourceRow(turnID: turnID, source: source, kind: kind)
                    }
                }
                if selection.hasMore {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        Label(
                            expanded ? String(localized: "Show Less") : String(localized: "Show All \(selection.albums.count)"),
                            systemImage: expanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.detail)
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    /// „· ausgewählt aus 157 passenden Alben“ – oder ohne Zitat „· 157 passende Alben“ bzw. „· 250 von 353 …“.
    private var summary: String {
        if kind == .film {
            if matchCount == 1 { return String(localized: "· 1 matching film") }
            if selection.isCited { return String(localized: "· chosen from \(matchCount) matching films") }
            if offeredCount < matchCount { return String(localized: "· \(offeredCount) of \(matchCount) matching films") }
            return String(localized: "· \(matchCount) matching films")
        }
        if matchCount == 1 { return String(localized: "· 1 matching album") }
        if selection.isCited { return String(localized: "· chosen from \(matchCount) matching albums") }
        if offeredCount < matchCount { return String(localized: "· \(offeredCount) of \(matchCount) matching albums") }
        return String(localized: "· \(matchCount) matching albums")
    }
}

/// Kopfzeile einer Medienliste unter einer Antwort: in einer Zeile, wenn sie hineinpasst – sonst oben der Titel mit
/// dem Knopf, darunter die Zählung. Kein Teil bricht mitten im Text um; zu Langes wird mit „…“ gekürzt.
private struct MediaListHeader<Accessory: View>: View {
    let title: LocalizedStringKey
    /// „· ausgewählt aus 157 passenden Filmen“ – in der zweizeiligen Fassung ohne den Punkt vorne.
    let summary: String
    var help: String?
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                titleText
                summaryText(summary)
                Spacer(minLength: 8)
                accessory()
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    titleText
                    Spacer(minLength: 8)
                    accessory()
                }
                summaryText(summary.hasPrefix("· ") ? String(summary.dropFirst(2)) : summary)
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.detail.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func summaryText(_ text: String) -> some View {
        Text(text)
            .font(.detail)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(help ?? text)
    }
}

/// Songs aus einer Antwort auf eine Songfrage – mit Cover und ▶︎ für den einzelnen Song. Findet sich kein Song,
/// kommen die Alben wie bei anderen Musikfragen. Die Titel stehen schon in den Quellen (Titellisten): Die Liste
/// erscheint sofort, Cover und Abspielen lädt jede Zeile selbst nach.
private struct MusicSongSection: View {
    let turnID: ChatTurn.ID
    let text: String
    let isFinal: Bool
    let sources: [ChatSource]
    let matchCount: Int
    @State private var expanded = false

    /// Erste Zeile des Listeneintrags („Künstler – Album (Jahr) · Genre“) – ohne Titelliste.
    static func albumLine(of source: ChatSource) -> String {
        String(source.text.split(separator: "\n", maxSplits: 1).first ?? "")
    }

    /// Erst wenn die Antwort fertig ist – sonst würden halb geschriebene Titel kurz falsch passen.
    private var songs: [MusicSongMatcher.Song] {
        isFinal ? MusicSongMatcher.songs(in: text, tracks: MusicSongMatcher.tracks(in: sources)) : []
    }

    var body: some View {
        let songs = songs
        if !songs.isEmpty {
            songList(songs)
        } else if isFinal {
            MusicSourceList(
                turnID: turnID,
                selection: MusicSourceSelection(
                    sources: sources, cited: ChatPrompt.citedNumbersInOrder(in: text), isFinal: true
                ),
                offeredCount: sources.count, matchCount: matchCount, canSave: true
            )
        }
    }

    private func songList(_ songs: [MusicSongMatcher.Song]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MediaListHeader(
                title: "Songs From Your Collection",
                summary: songs.count == 1 ? String(localized: "· 1 song") : String(localized: "· \(songs.count) songs")
            ) {
                SaveAsPlaylistButton(turnID: turnID, content: .songs(songs), sources: sources)
            }
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(expanded ? songs : Array(songs.prefix(MusicSourceSelection.visibleCount)), id: \.self) { song in
                    if let source = sources.first(where: { $0.number == song.number }) {
                        MusicSongRow(turnID: turnID, source: source, title: song.title)
                    }
                }
            }
            if songs.count > MusicSourceSelection.visibleCount {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Label(
                        expanded ? String(localized: "Show Less") : String(localized: "Show All \(songs.count)"),
                        systemImage: expanded ? "chevron.up" : "chevron.down"
                    )
                    .font(.detail)
                }
                .buttonStyle(.borderless)
                .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// „Als Playlist speichern“ über der Song- bzw. Albenliste einer Musik-Antwort: dasselbe Menü wie überall
/// (neue Playlist oder bestehende, mit Häkchen bzw. „3 von 8“). Die Alben werden dafür einmal geladen.
private struct SaveAsPlaylistButton: View {
    enum Content: Hashable {
        /// Erkannte Songs in der Reihenfolge der Antwort.
        case songs([MusicSongMatcher.Song])
        /// Nummern der genannten Alben.
        case albums([Int])
    }

    @Environment(ChatController.self) private var chat
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let content: Content
    let sources: [ChatSource]
    @State private var candidates: [MediaCollectionCandidate]?

    var body: some View {
        AddToMediaCollectionMenu(
            candidates: candidates, title: String(localized: "Save as Playlist"), itemTitle: nil, style: .header,
            suggestedName: chat.question(answeredBy: turnID).map(MusicPlaylistBuilder.playlistName(for:))
        )
        .task(id: content) {
            candidates = nil
            candidates = await load()
        }
    }

    private var numbers: [Int] {
        switch content {
        case .songs(let songs):
            var seen = Set<Int>()
            return songs.map(\.number).filter { seen.insert($0).inserted }
        case .albums(let numbers):
            return Array(numbers.prefix(MusicPlaylistBuilder.maxAlbums))
        }
    }

    /// Alben zugleich laden – jedes prüft die Erreichbarkeit seiner Fundorte.
    private func load() async -> [MediaCollectionCandidate] {
        let paths = numbers.compactMap { number in sources.first { $0.number == number }.map { (number, $0.path) } }
        let media = media
        let hits = await withTaskGroup(of: (Int, MediaHit?).self) { group in
            for (number, path) in paths {
                group.addTask { (number, await media.hit(forPath: path)) }
            }
            var result: [Int: MediaHit] = [:]
            for await (number, hit) in group { result[number] = hit }
            return result
        }
        switch content {
        case .songs(let songs): return MusicPlaylistBuilder.candidates(songs: songs, hits: hits)
        case .albums(let numbers): return MusicPlaylistBuilder.candidates(albums: numbers, hits: hits)
        }
    }
}

/// „Als Filmsammlung speichern“ unter einer Film-Antwort: die Filme der Liste, mit einer Abfrage geladen.
private struct SaveAsFilmCollectionButton: View {
    @Environment(ChatController.self) private var chat
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let sources: [ChatSource]
    @State private var candidates: [MediaCollectionCandidate]?

    var body: some View {
        AddToMediaCollectionMenu(
            candidates: candidates, title: String(localized: "Save as Film Collection"), itemTitle: nil, style: .header,
            suggestedName: chat.question(answeredBy: turnID).map(MusicPlaylistBuilder.playlistName(for:))
        )
        .task(id: sources.map(\.path)) {
            candidates = nil
            let byPath = await media.collectionCandidates(forPaths: sources.map(\.path))
            candidates = FilmCollectionBuilder.candidates(sources, byPath: byPath)
        }
    }
}

/// Cover bzw. Poster einer Chat-Quelle: gespeichert (sofort da) oder aus dem Eintrag.
private struct ChatMusicArtwork: View {
    let source: ChatSource
    let hit: MediaHit?
    var kind: MediaItemKind = .album
    var size: CGFloat = 28

    var body: some View {
        if let artwork = source.artwork {
            MediaArtwork(file: artwork.isEmpty ? nil : artwork, kind: kind, size: size)
        } else if let hit {
            MediaArtwork(hit: hit, size: size)
        } else {
            RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: size, height: size)
        }
    }
}

private struct MusicSongRow: View {
    @Environment(ChatController.self) private var chat
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let source: ChatSource
    /// Titel wie in der Titelliste.
    let title: String
    @State private var hit: MediaHit?

    /// Der Titel im Album – zum Abspielen (gleicher Name, aus irgendeiner Fassung).
    private var track: MediaTrack? {
        hit?.versions.lazy.flatMap(\.tracks).first { $0.title == title }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                chat.showPreview(source, in: turnID, track: title)
            } label: {
                HStack(spacing: 8) {
                    Text(verbatim: "[\(source.number)]")
                        .font(.badge.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                    ChatMusicArtwork(source: source, hit: hit)
                    (Text(verbatim: "♪ " + title).fontWeight(.medium)
                        + Text(verbatim: " · " + MusicSongSection.albumLine(of: source)).foregroundStyle(.secondary))
                        .font(.detail)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show in Preview")

            Button {
                if let hit, let track { MediaPlayer.play(track, of: hit) }
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(track == nil || hit?.playableVersion == nil)
            .help("Play Song")
        }
        .contextMenu {
            Button("Show in Preview") { chat.showPreview(source, in: turnID, track: title) }
            Button("Play Song") { if let hit, let track { MediaPlayer.play(track, of: hit) } }
                .disabled(track == nil || hit?.playableVersion == nil)
            Divider()
            if let hit, let track {
                AddToMediaCollectionMenu.song(track, of: hit)
            } else {
                Button("Add Song to a Playlist") {}.disabled(true)
            }
            AddToMediaCollectionMenu.item(hit, kind: .album)
        }
        .task(id: source.path) {
            hit = await media.hit(forPath: source.path)
        }
    }
}

private struct MusicSourceRow: View {
    @Environment(ChatController.self) private var chat
    @Environment(MediaController.self) private var media
    let turnID: ChatTurn.ID
    let source: ChatSource
    var kind: MediaItemKind = .album
    @State private var hit: MediaHit?

    private var playLabel: LocalizedStringKey { kind == .film ? "Play Film" : "Play Album" }

    /// Album: „Künstler – Album (Jahr) · Genre“; Film: „Titel (Jahr)“ und grau die Genres.
    private var label: Text {
        guard kind == .film else { return Text(MusicSongSection.albumLine(of: source)) }
        let line = FilmPrompt.titleAndGenres(of: source)
        guard let genres = line.genres else { return Text(line.title) }
        return Text(line.title) + Text(verbatim: " · " + TMDbGenre.localizedList(genres)).foregroundStyle(.secondary)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                chat.showPreview(source, in: turnID)
            } label: {
                HStack(spacing: 8) {
                    Text(verbatim: "[\(source.number)]")
                        .font(.badge.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                    ChatMusicArtwork(source: source, hit: hit, kind: kind)
                        .frame(width: 28)
                    label
                        .font(.detail)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show in Preview")

            Button {
                if let hit { MediaPlayer.play(hit) }
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(hit?.playableVersion == nil)
            .help(playLabel)
        }
        .contextMenu {
            Button("Show in Preview") { chat.showPreview(source, in: turnID) }
            Button(playLabel) { if let hit { MediaPlayer.play(hit) } }
                .disabled(hit?.playableVersion == nil)
            Divider()
            AddToMediaCollectionMenu.item(hit, kind: kind)
        }
        .task(id: source.path) {
            hit = await media.hit(forPath: source.path)
        }
    }
}
