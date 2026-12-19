import AppKit
import SwiftUI

/// Trefferzeile für ein Album oder einen Film: Cover, Angaben, Fundorte, ggf. der gefundene Liedtitel.
struct MediaResultRow: View {
    let result: DocumentResult
    let hit: MediaHit
    /// Ausgangsdokument im Ähnlich-Modus: Marke statt Relevanz.
    var isSource = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            MediaArtwork(hit: hit, size: 44)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(hit.summary.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    if isSource {
                        SourceBadge()
                    } else if hit.isTitleMatch {
                        TitleMatchBadge()
                    } else {
                        RelevanceBadge(score: result.score)
                    }
                }

                Text(MediaHitText.facts(hit))
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                locationLine
                    .font(.detail)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let track = hit.matchedTrack {
                    Button {
                        MediaPlayer.play(track, of: hit)
                    } label: {
                        Label(MediaHitText.trackLine(track, in: hit), systemImage: "music.note")
                            .font(.hint)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(hit.playableVersion == nil)
                    .help("Play This Track")
                    .padding(.top, 2)
                }
            }

            Button {
                MediaPlayer.play(hit)
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(hit.playableVersion == nil)
            .help(hit.kind == .album ? "Play Album" : "Play Film")
            .accessibilityLabel(hit.kind == .album ? "Play Album" : "Play Film")
        }
        .padding(.vertical, 6)
    }

    /// „Music_Lossless (ALAC) · auch in: Music“ – nicht erreichbar in Orange.
    private var locationLine: Text {
        guard let preferred = hit.preferred else { return Text(verbatim: "") }
        var line = Text(MediaHitText.locationLabel(preferred, kind: hit.kind, short: true)).foregroundStyle(.secondary)
        let others = hit.versions.dropFirst().map(\.label)
        if !others.isEmpty {
            line = line + Text(verbatim: " · ").foregroundStyle(.secondary)
                + Text("also in: \(others.joined(separator: ", "))").foregroundStyle(.secondary)
        }
        if hit.playableVersion == nil {
            line = line + Text(verbatim: " · ").foregroundStyle(.secondary)
                + Text("Not Connected").foregroundStyle(.orange)
        }
        return line
    }
}

/// Kleine Marke für Titel-Treffer. In der ausgewählten (blauen) Zeile weiß statt blau.
struct TitleMatchBadge: View {
    @Environment(\.backgroundProminence) private var prominence

    private var isOnSelection: Bool { prominence == .increased }

    var body: some View {
        Text("Title")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(isOnSelection ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.15)))
            .foregroundStyle(isOnSelection ? Color.white : Color.accentColor)
            .help("Matches the title, artist or a track")
    }
}

/// Cover aus dem Zwischenspeicher, sonst ein Symbol.
struct MediaArtwork: View {
    let file: String?
    let kind: MediaItemKind
    let size: CGFloat

    init(hit: MediaHit, size: CGFloat) {
        self.init(file: hit.details.artworkFile, kind: hit.kind, size: size)
    }

    /// Nur mit der Cover-Datei – ohne den Eintrag aus dem Index (Chat).
    init(file: String?, kind: MediaItemKind, size: CGFloat) {
        self.file = file
        self.kind = kind
        self.size = size
    }

    var body: some View {
        Group {
            if let image = MediaArtworkCache.image(named: file) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.12, style: .continuous).fill(.quaternary)
                    Image(systemName: kind == .album ? "music.note" : "film")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.secondary)
                }
            }
        }
        // Filmposter im Hochformat (2:3), Cover quadratisch.
        .frame(width: isPoster ? size * 2 / 3 : size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
    }

    private var isPoster: Bool { kind == .film && file != nil }
}

/// Geladene Cover im Speicher – die Liste zeichnet Zeilen oft neu.
@MainActor
enum MediaArtworkCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(named file: String?) -> NSImage? {
        guard let file else { return nil }
        if let cached = cache.object(forKey: file as NSString) { return cached }
        guard let directory = try? MediaArtworkStore.defaultDirectory(),
              let image = NSImage(contentsOf: directory.appending(path: file)) else { return nil }
        cache.setObject(image, forKey: file as NSString)
        return image
    }
}

/// Texte für Medien in Trefferzeile und Vorschau.
enum MediaHitText {
    /// Album: „Depeche Mode · 1990 · Synthpop · 9 Titel“; Film: „2007 · 2 h 2 min · Ton: DE, EN“.
    static func facts(_ hit: MediaHit) -> String {
        let summary = hit.summary
        var parts: [String?] = []
        switch hit.kind {
        case .album:
            parts = [summary.artist, summary.year.map(String.init), summary.genre, trackCount(hit.tracks.count)]
        case .film:
            let audio = hit.preferred?.effectiveAudioLanguages ?? []
            parts = [
                summary.year.map(String.init), summary.genre, summary.duration.map(MediaProfile.durationText),
                audio.isEmpty ? nil : String(localized: "Audio:") + " " + audio.map { $0.uppercased() }.joined(separator: ", "),
                hit.preferred?.isOriginalVersion == true ? String(localized: "Original Version") : nil
            ]
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    static func trackCount(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: String(localized: "1 track")
        default: String(localized: "\(count) tracks")
        }
    }

    /// „Music_Lossless (ALAC, 2 CDs)“ bzw. „movies_german · Extended (M4V, DE)“.
    static func locationLabel(_ version: MediaVersion, kind: MediaItemKind, short: Bool) -> String {
        var facts = [version.format].compactMap { $0 }
        if let parts = MediaProfile.partCount(version, kind: kind) { facts.append(parts) }
        if version.isOriginalVersion { facts.append(String(localized: "Original")) }
        let audio = version.effectiveAudioLanguages
        if !audio.isEmpty {
            facts.append(short
                ? audio.map { $0.uppercased() }.joined(separator: ", ")
                : audio.compactMap(MediaProfile.languageName).joined(separator: ", "))
        }
        return facts.isEmpty ? version.label : "\(version.label) (\(facts.joined(separator: ", ")))"
    }

    /// „6. Enjoy The Silence“
    static func trackLine(_ track: MediaTrack, in hit: MediaHit) -> String {
        let number = track.number ?? ((hit.tracks.firstIndex(of: track) ?? 0) + 1)
        return "\(number). \(track.title)"
    }
}
