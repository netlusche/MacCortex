import AppKit
import SwiftUI

/// Vorschau eines Albums oder Films: Cover, Angaben, alle Fassungen (je abspielbar und im Finder zu zeigen)
/// und die Titelliste bzw. die Teile eines Films.
struct MediaPreview: View {
    @Environment(MediaController.self) private var media
    let hit: MediaHit
    /// Große Vorschau: Cover neben den Angaben, mehr Platz.
    var wide = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                section(hit.kind == .album ? "Locations" : "Versions") {
                    ForEach(Array(hit.ordered.enumerated()), id: \.element.id) { index, location in
                        if index > 0 { Divider() }
                        LocationRow(hit: hit, location: location, isPreferred: index == 0)
                    }
                }
                if hit.kind == .album, !hit.tracks.isEmpty {
                    section("Tracks") {
                        ForEach(Array(hit.tracks.enumerated()), id: \.offset) { index, track in
                            TrackRow(hit: hit, track: track, number: track.number ?? index + 1)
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
            let preferred = hit.preferred
            return [
                summary.year.map(String.init), summary.genre, summary.duration.map(MediaProfile.durationText),
                preferred.flatMap { location in location.width.flatMap { width in location.height.map { "\(width)×\($0)" } } }
            ].compactMap { $0 }.joined(separator: " · ")
        }
    }

    @ViewBuilder
    private var playButton: some View {
        if hit.playableLocation != nil {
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

    private func library(of location: MediaLocationRecord?) -> MediaLibrary? {
        guard let location else { return nil }
        return media.libraries.first { $0.id == location.libraryID }?.library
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

private struct LocationRow: View {
    @Environment(MediaController.self) private var media
    let hit: MediaHit
    let location: MediaLocationRecord
    let isPreferred: Bool

    private var isAvailable: Bool { hit.availableLocationIDs.contains(location.id) }
    private var library: MediaLibrary? { media.libraries.first { $0.id == location.libraryID }?.library }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(location.libraryName)
                        .fontWeight(.medium)
                    if isPreferred, hit.ordered.count > 1 {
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
                Text((location.path as NSString).abbreviatingWithTildeInPath)
                    .font(.detail)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(location.path)
            }
            Spacer(minLength: 8)
            if isAvailable {
                Button {
                    MediaPlayer.play(location.playableURLs)
                } label: {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.borderless)
                .help("Play This Version")
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: location.path)])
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

    /// „ALAC · 489 MB“ bzw. „AVI · Ton: Deutsch · Untertitel: Englisch · 803 MB“.
    private var details: String {
        var parts = [location.format].compactMap { $0 }
        if location.isOriginalVersion { parts.append(String(localized: "Original Version")) }
        let audio = location.effectiveAudioLanguages.compactMap(MediaProfile.languageName)
        if !audio.isEmpty { parts.append(String(localized: "Audio:") + " " + audio.joined(separator: ", ")) }
        let subtitles = location.subtitleLanguages.compactMap(MediaProfile.languageName)
        if !subtitles.isEmpty {
            parts.append(String(localized: "Subtitles:") + " " + subtitles.joined(separator: ", "))
        } else if !location.subtitles.isEmpty {
            parts.append(String(localized: "Subtitles"))
        }
        if location.size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: location.size, countStyle: .file))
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
    private var canPlay: Bool { hit.playableLocation != nil }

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
