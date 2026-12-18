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
                    .disabled(hit.playableLocation == nil)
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
            .disabled(hit.playableLocation == nil)
            .help(hit.kind == .album ? "Play Album" : "Play Film")
            .accessibilityLabel(hit.kind == .album ? "Play Album" : "Play Film")
        }
        .padding(.vertical, 6)
    }

    /// „Music_Lossless (ALAC) · auch in: Music“ – nicht erreichbar in Orange.
    private var locationLine: Text {
        guard let preferred = hit.preferred else { return Text(verbatim: "") }
        var line = Text(MediaHitText.locationLabel(preferred, short: true)).foregroundStyle(.secondary)
        let others = hit.ordered.dropFirst().map(\.libraryName)
        if !others.isEmpty {
            line = line + Text(verbatim: " · ").foregroundStyle(.secondary)
                + Text("also in: \(others.joined(separator: ", "))").foregroundStyle(.secondary)
        }
        if hit.playableLocation == nil {
            line = line + Text(verbatim: " · ").foregroundStyle(.secondary)
                + Text("Not Connected").foregroundStyle(.orange)
        }
        return line
    }
}

/// Kleine Marke für Titel-Treffer.
struct TitleMatchBadge: View {
    var body: some View {
        Text("Title")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            .foregroundStyle(Color.accentColor)
            .help("Matches the title, artist or a track")
    }
}

/// Cover aus dem Zwischenspeicher, sonst ein Symbol.
struct MediaArtwork: View {
    let hit: MediaHit
    let size: CGFloat

    var body: some View {
        Group {
            if let image = MediaArtworkCache.image(named: hit.details.artworkFile) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.12, style: .continuous).fill(.quaternary)
                    Image(systemName: hit.kind == .album ? "music.note" : "film")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
    }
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

    /// „Music_Lossless (ALAC)“ bzw. „movies_german (AVI, DE)“.
    static func locationLabel(_ location: MediaLocationRecord, short: Bool) -> String {
        var facts = [location.format].compactMap { $0 }
        if location.isOriginalVersion { facts.append(String(localized: "Original")) }
        let audio = location.effectiveAudioLanguages
        if !audio.isEmpty {
            facts.append(short
                ? audio.map { $0.uppercased() }.joined(separator: ", ")
                : audio.compactMap(MediaProfile.languageName).joined(separator: ", "))
        }
        return facts.isEmpty ? location.libraryName : "\(location.libraryName) (\(facts.joined(separator: ", ")))"
    }

    /// „6. Enjoy The Silence“
    static func trackLine(_ track: MediaTrack, in hit: MediaHit) -> String {
        let number = track.number ?? ((hit.tracks.firstIndex(of: track) ?? 0) + 1)
        return "\(number). \(track.title)"
    }
}
