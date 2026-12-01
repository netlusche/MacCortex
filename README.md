# MacCortex

Persönliches, vollständig lokales „Second Brain“ für macOS (Apple Silicon, macOS 14+).
Dokumente werden mit macOS-Bordmitteln gelesen, über [Ollama](https://ollama.com) lokal vektorisiert und sind per semantischer Suche und RAG-Chat durchsuchbar. Es verlassen keine Daten den Mac.

## Status

| Etappe | Inhalt | Stand |
|---|---|---|
| 1 | Grundgerüst, Ollama-Service, Ollama-Autostart, Dashboard-Shell | ✅ |
| 2 | Vektorspeicher, Scanner, Extraktion, Chunking, Indexierung | ✅ |
| 3 | Semantische Suche, „Im Finder anzeigen“ | ✅ |
| 4a | RAG-Chat mit Quellenangaben | ✅ |
| 4b | Globaler Hotkey (⌥Space), Menüleiste, Start bei Anmeldung | ✅ |

## Voraussetzungen

- Xcode bzw. Command Line Tools mit Swift 6
- Ollama-App (`brew install --cask ollama-app`)
- Embedding-Modell: `ollama pull bge-m3`

## Bauen & Starten

```bash
scripts/build-app.sh --install --open
```

Das Skript baut einen Release-Build, signiert ad hoc – **ohne App-Sandbox** – und verschiebt die App nach `~/Applications/MacCortex.app` (beendet vorher eine laufende Instanz). Ohne `--install` bleibt die App in `build/`.

## Signatur

Damit macOS MacCortex nach jedem Update als dieselbe App erkennt (Ordnerzugriffe und Anmeldeobjekt bleiben erhalten), einmalig eine lokale Signatur-Identität anlegen:

```bash
scripts/create-signing-identity.sh
```

`build-app.sh` signiert danach automatisch mit „MacCortex Local Signing“ (sonst ad hoc mit Warnung). Andere Identität, z. B. eine Developer ID: `MACCORTEX_SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh --install`.
Entfernen: `security delete-identity -c "MacCortex Local Signing"`.

## Tests

```bash
swift test
```

Integrationstests gegen die lokale Ollama-Instanz:

```bash
MACCORTEX_INTEGRATION=1 swift test --filter Integration
```

Extraktions-Report für einen echten Ordner (landet in `build/extraction-report.md`):

```bash
MACCORTEX_REPORT_FOLDER=~/_TestOrdner_MacCortex swift test --filter ExtractionReport
```

## Indexierung

- Index: `~/Library/Application Support/MacCortex/index.sqlite` (SQLite, Embeddings als Float32)
- Formate: `.txt` `.md` `.pdf` `.docx` `.doc` `.rtf` `.odt` `.pptx` (inkl. Notizen) `.xlsx` `.ods` `.pages` `.key` `.numbers`
- Inkrementell: Änderungsdatum/Größe → SHA-256 → nur geänderte Inhalte werden neu eingebettet
- Cloud-Platzhalter (iCloud, Google Drive, OneDrive) werden nicht heruntergeladen, sondern übersprungen
- Ausgeschaltete Ordner werden beim nächsten Sync aus dem Index entfernt

## Suche

- Exakte Cosine-Suche im Arbeitsspeicher (Accelerate), Treffer pro Dokument gruppiert
- Live-Suche ~400 ms nach dem Tippen; ↓ wählt Treffer, ⏎/Doppelklick öffnet, ⌘⏎ zeigt im Finder
- Relevanzfilter: mindestens 40 % und höchstens 20 Punkte unter dem besten Treffer
- Qualitätstest mit bge-m3: `MACCORTEX_INTEGRATION=1 MACCORTEX_REPORT_FOLDER=~/_TestOrdner_MacCortex swift test --filter searchQuality`

## Chat

- Bis zu 8 passende Textstellen (max. ~8.000 Zeichen) als nummerierte Quellen; Antwort nur auf dieser Basis
- Ohne passende Quellen: direkte Antwort „Dazu finde ich nichts in deinen Dokumenten.“ – ohne Modell-Aufruf
- Verweise `[n]` im Text sind klickbar (zeigen die Datei im Finder); Verlauf gilt nur für die Sitzung
- Modelle ohne eigene Kontextlänge bekommen `num_ctx` 16384; „thinking“-Modelle laufen mit `think: false`

## Systemintegration

- Globaler Hotkey (Standard **⌥Space**, wählbar in den Einstellungen): holt die Suche nach vorne bzw. blendet MacCortex wieder aus
- Menüleisten-Symbol mit Status, Suche, Chat, Sync und Einstellungen; Fenster schließen beendet die App nicht
- „Beim Anmelden starten“ (`SMAppService`): kein Fenster, Ollama wird nicht gestartet, Sync nur wenn Ollama schon läuft
- Für den Start bei Anmeldung installieren: `scripts/build-app.sh --install` (→ `~/Applications/MacCortex.app`)

## Ollama-Verhalten

- MacCortex spricht nur per HTTP mit `http://localhost:11434` (änderbar in den Einstellungen).
- Läuft Ollama nicht, startet MacCortex die Ollama-App beim Öffnen bzw. bei einer Nutzeraktion – nie im Hintergrund.
- MacCortex beendet Ollama nie.

## Architektur

```
Sources/MacCortex/
├─ App/                 App-Einstieg, Einstellungen
├─ Services/Ollama/     HTTP-Client, DTOs, Launcher
├─ ViewModels/          Observable-Controller
└─ Views/               SwiftUI-Oberfläche
```
