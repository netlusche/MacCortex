import AppKit
import SwiftUI

/// Vorschau eines Albums oder Films: Cover, Angaben, alle Fassungen (je abspielbar und im Finder zu zeigen)
/// und die Titelliste bzw. die Teile eines Films.
struct MediaPreview: View {
    @Environment(MediaController.self) private var media
    @Environment(AppSettings.self) private var settings
    let hit: MediaHit
    @State private var isMatching = false
    /// Große Vorschau: Cover neben den Angaben, mehr Platz.
    var wide = false

    /// Kennung der Zeile des markierten Titels – zum Hinscrollen.
    private static let matchedTrackID = "matched-track"

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let film = hit.details.film {
                    filmDetails(film)
                }
                section(hit.kind == .album ? "Locations" : "Versions") {
                    ForEach(Array(hit.versions.enumerated()), id: \.element.id) { index, version in
                        if index > 0 { Divider() }
                        VersionRow(hit: hit, version: version, isPreferred: index == 0)
                    }
                }
                if hit.kind == .album, !hit.tracks.isEmpty {
                    section("Tracks") {
                        let isMultiDisc = hit.preferred?.isMultiPart == true
                        ForEach(Array(hit.tracks.enumerated()), id: \.offset) { index, track in
                            // Mehrere CDs: Zwischenüberschrift „CD n“ vor dem ersten Titel jeder CD.
                            if isMultiDisc, let disc = track.disc, index == 0 || hit.tracks[index - 1].disc != disc {
                                Text("CD \(disc)")
                                    .font(.detail.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, index == 0 ? 0 : 10)
                                    .padding(.bottom, 2)
                            }
                            TrackRow(hit: hit, track: track, number: track.number ?? index + 1)
                                .id(hit.matchedTrack == track ? Self.matchedTrackID : "track-\(index)")
                        }
                    }
                } else if hit.kind == .film, hit.tracks.count > 1 {
                    section("Parts") {
                        ForEach(Array(hit.tracks.enumerated()), id: \.offset) { index, track in
                            TrackRow(hit: hit, track: track, number: index + 1)
                        }
                    }
                }
            }
            .padding(wide ? 28 : 16)
            .frame(maxWidth: wide ? 760 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Markierter Titel (Suche nach einem Lied, Song aus dem Chat): in die Mitte holen.
        .task(id: hit.matchedTrack?.title) {
            guard hit.matchedTrack != nil else { return }
            proxy.scrollTo(Self.matchedTrackID, anchor: .center)
        }
        }
        .sheet(isPresented: $isMatching) { FilmMatchSheet(hit: hit) }
    }

    // MARK: Filmangaben (TMDb)

    private func filmDetails(_ film: TMDbMovie) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if film.originalTitle != hit.summary.title {
                let language = film.originalLanguage.flatMap(MediaProfile.languageName).map { " (\($0))" } ?? ""
                detailLine("Original title:", film.originalTitle + language)
            }
            if let director = film.director { detailLine("Directed by:", director) }
            if !film.cast.isEmpty { detailLine("Starring:", film.cast.joined(separator: ", ")) }
            if let overview = film.localizedOverview() {
                Text(overview)
                    .font(.hint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            HStack(spacing: 6) {
                Text("Details from TMDb")
                if settings.tmdbEnabled, media.hasTMDbKey {
                    Text(verbatim: "·")
                    Button("Wrong Film? Choose Another …") { isMatching = true }
                        .buttonStyle(.link)
                }
            }
            .font(.badge)
            .foregroundStyle(.secondary)
        }
    }

    private func detailLine(_ label: LocalizedStringKey, _ value: String) -> some View {
        (Text(label).foregroundStyle(.secondary) + Text(verbatim: " " + value))
            .font(.detail)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Kopf

    @ViewBuilder
    private var header: some View {
        let layout = wide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            MediaArtwork(hit: hit, size: wide ? 200 : 140)
            VStack(alignment: .leading, spacing: 6) {
                Text(hit.summary.title)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if hit.kind == .album, let artist = hit.summary.artist {
                    Text(artist)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                Text(facts)
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                playButton
                    .padding(.top, 6)
                if hit.kind == .film, hit.details.film == nil, settings.tmdbEnabled, media.hasTMDbKey {
                    Button("Find Film on TMDb …") { isMatching = true }
                        .buttonStyle(.link)
                        .font(.hint)
                }
            }
        }
    }

    /// Ohne Künstler (steht schon darüber): „1990 · Synthpop · 9 Titel“.
    private var facts: String {
        let summary = hit.summary
        switch hit.kind {
        case .album:
            return [summary.year.map(String.init), summary.genre, MediaHitText.trackCount(hit.tracks.count)]
                .compactMap { $0 }.joined(separator: " · ")
        case .film:
            let preferred = hit.preferred?.primary
            return [
                summary.year.map(String.init), summary.genre, summary.duration.map(MediaProfile.durationText),
                preferred.flatMap { location in location.width.flatMap { width in location.height.map { "\(width)×\($0)" } } },
                hit.details.film?.rating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) }
            ].compactMap { $0 }.joined(separator: " · ")
        }
    }

    @ViewBuilder
    private var playButton: some View {
        if hit.playableVersion != nil {
            Button {
                MediaPlayer.play(hit)
            } label: {
                Label(hit.kind == .album ? "Play Album" : "Play Film", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .help(MediaPlayer.isVLCInstalled ? "Plays in VLC" : "Plays in QuickTime Player")
        } else if let library = library(of: hit.preferred), library.remountURL != nil {
            ConnectButton(library: library)
        } else {
            Label("Not Reachable", systemImage: "exclamationmark.triangle")
                .font(.detail)
                .foregroundStyle(.orange)
        }
    }

    private func library(of version: MediaVersion?) -> MediaLibrary? {
        guard let version else { return nil }
        return media.libraries.first { $0.id == version.libraryID }?.library
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) { content() }
        }
    }
}

// MARK: Fassung / Fundort

private struct VersionRow: View {
    @Environment(MediaController.self) private var media
    let hit: MediaHit
    let version: MediaVersion
    let isPreferred: Bool

    private var isAvailable: Bool { hit.isAvailable(version) }
    private var library: MediaLibrary? { media.libraries.first { $0.id == version.libraryID }?.library }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(version.label)
                        .fontWeight(.medium)
                    if isPreferred, hit.versions.count > 1 {
                        Text("Preferred")
                            .font(.badge)
                            .padding(.horizontal, 5)
                            .background(Capsule().fill(.quaternary))
                    }
                }
                Text(details)
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Je CD bzw. Teil ein Pfad.
                ForEach(version.parts, id: \.id) { part in
                    Text((part.path as NSString).abbreviatingWithTildeInPath)
                        .font(.detail)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(part.path)
                }
            }
            Spacer(minLength: 8)
            if isAvailable {
                Button {
                    MediaPlayer.play(version.playableURLs)
                } label: {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.borderless)
                .help("Play This Version")
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(version.parts.map { URL(fileURLWithPath: $0.path) })
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("Reveal in Finder")
            } else if let library, library.remountURL != nil {
                ConnectButton(library: library)
            } else {
                Text("Not Reachable")
                    .font(.detail)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 8)
    }

    /// „ALAC · 2 CDs · 489 MB“ bzw. „AVI · Ton: Deutsch · Untertitel: Englisch · 803 MB“.
    private var details: String {
        var parts = [version.format].compactMap { $0 }
        if let count = MediaProfile.partCount(version, kind: hit.kind) { parts.append(count) }
        if version.isOriginalVersion { parts.append(String(localized: "Original Version")) }
        let audio = version.effectiveAudioLanguages.compactMap(MediaProfile.languageName)
        if !audio.isEmpty { parts.append(String(localized: "Audio:") + " " + audio.joined(separator: ", ")) }
        let subtitles = version.subtitleLanguages.compactMap(MediaProfile.languageName)
        if !subtitles.isEmpty {
            parts.append(String(localized: "Subtitles:") + " " + subtitles.joined(separator: ", "))
        } else if version.hasSubtitles {
            parts.append(String(localized: "Subtitles"))
        }
        if version.size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: version.size, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: Titel

private struct TrackRow: View {
    let hit: MediaHit
    let track: MediaTrack
    let number: Int
    @State private var isHovering = false

    private var isMatched: Bool { hit.matchedTrack == track }
    private var canPlay: Bool { hit.playableVersion != nil }

    var body: some View {
        HStack(spacing: 8) {
            // Nummer; beim Darüberfahren ein Knopf zum Abspielen.
            Button {
                MediaPlayer.play(track, of: hit)
            } label: {
                ZStack {
                    Text("\(number)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .opacity(isHovering && canPlay ? 0 : 1)
                    if isHovering && canPlay {
                        Image(systemName: "play.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(width: 24, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!canPlay)
            Text(track.title)
                .fontWeight(isMatched ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.hint)
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isMatched ? Color.accentColor.opacity(0.14) : (isHovering ? Color.primary.opacity(0.05) : .clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) { if canPlay { MediaPlayer.play(track, of: hit) } }
        .help(canPlay ? "Double-click to play" : "")
        .contextMenu {
            Button(hit.kind == .album ? "Play Song" : "Play") { MediaPlayer.play(track, of: hit) }
                .disabled(!canPlay)
            if hit.kind == .album {
                Divider()
                AddToMediaCollectionMenu.song(track, of: hit)
            }
        }
    }
}

// MARK: Verbinden

private struct ConnectButton: View {
    @Environment(MediaController.self) private var media
    let library: MediaLibrary

    var body: some View {
        if media.connecting.contains(library.id) {
            ProgressView().controlSize(.small)
        } else {
            Button("Connect") { Task { await media.connect(library) } }
                .help("Connect the network drive “\(library.name)”")
        }
    }
}
