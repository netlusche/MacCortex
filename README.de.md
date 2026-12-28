<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="App-Icon von MacCortex">

# MacCortex

**Dein privates, vollständig lokales Second Brain für macOS.**<br>
Dokumente indexieren, nach Bedeutung durchsuchen und mit ihnen chatten – ohne dass ein einziges Byte deinen Mac verlässt.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#-voraussetzungen)
[![Apple Silicon](https://img.shields.io/badge/Apple-Silicon-555555?logo=apple&logoColor=white)](#-voraussetzungen)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://www.swift.org)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?logo=swift&logoColor=white)](https://developer.apple.com/xcode/swiftui/)
[![Ollama](https://img.shields.io/badge/LLM-Ollama-111111?logo=ollama&logoColor=white)](https://ollama.com)
[![100 % lokal](https://img.shields.io/badge/Datenschutz-100%25%20lokal-2EA44F?logo=lock&logoColor=white)](#-daten--datenschutz)
[![Lizenz: MIT](https://img.shields.io/badge/Lizenz-MIT-yellow.svg)](LICENSE)

[Funktionen](#-funktionen) · [Installation](#-installation) · [Benutzung](#-benutzung) · [So funktioniert es](#%EF%B8%8F-so-funktioniert-es) · [Fehlerbehebung](#-fehlerbehebung) · [Roadmap](#%EF%B8%8F-roadmap)

🇬🇧 [English version](README.md)

</div>

---

> [!NOTE]
> MacCortex ist in früher Entwicklung (**v0.13.0**). Die Oberfläche gibt es auf **Deutsch** und **Englisch** – sie folgt der Systemsprache und lässt sich unter **Einstellungen → Allgemein → Sprache** umstellen.

https://github.com/user-attachments/assets/65b47a20-3fa7-41e1-9ea3-c88fac68d7bb

<table>
  <tr>
    <td width="50%"><img src="docs/images/search-de.png" alt="Suche mit Vorschau und markierter Fundstelle"><br><sub>🔎 <b>Suche</b> – nach Bedeutung, mit Vorschau, die zur Fundstelle springt</sub></td>
    <td width="50%"><img src="docs/images/chat-de.png" alt="Chat-Antwort mit anklickbaren Quellen"><br><sub>💬 <b>Chat</b> – Antworten aus deinen Dokumenten mit anklickbaren Quellen</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/collection-de.png" alt="Mappen-Übersicht mit Zusammenfassung"><br><sub>💼 <b>Mappen</b> – Zusammenfassung und Beschreibungen vom lokalen Modell</sub></td>
    <td width="50%"><img src="docs/images/emergency-de.png" alt="Checkliste der Notfallmappe"><br><sub>🆘 <b>Notfallmappe</b> – wichtige Unterlagen nach Kategorien</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/music-de.png" alt="Chat-Antwort mit empfohlenen Songs, Covern und Album-Vorschau"><br><sub>🎵 <b>Musik im Chat</b> – Songs und Alben aus deiner eigenen Sammlung, direkt abspielbar</sub></td>
    <td width="50%"><img src="docs/images/films-de.png" alt="Chat-Antwort mit empfohlenen Filmen, Postern und Filmangaben"><br><sub>🎬 <b>Filme im Chat</b> – Vorschläge aus deiner Filmsammlung mit Poster und Angaben</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/media-collections-de.png" alt="Playlist mit Songs und Album-Vorschau"><br><sub>📀 <b>Mediensammlungen</b> – Playlists und Filmsammlungen, exportierbar</sub></td>
    <td width="50%"><img src="docs/images/media-search-de.png" alt="Suchergebnisse mit Alben und einem Film"><br><sub>🔎 <b>Mediatheken</b> – Alben und Filme in der Suche, mit Titelliste und Vorschau</sub></td>
  </tr>
</table>

<sub>Die Dokument-Screenshots zeigen Beispieldokumente – alle Namen und Nummern sind erfunden. Die Medien-Screenshots zeigen eine echte Musik- und Filmsammlung.</sub>

## 📑 Inhalt

- [✨ Funktionen](#-funktionen)
- [📋 Voraussetzungen](#-voraussetzungen)
- [🚀 Installation](#-installation)
- [🧭 Benutzung](#-benutzung) – [Übersicht](#übersicht) · [Tastenkürzel](#tastenkürzel) · [Dateinamen und Kopien](#dateinamen-und-kopien) · [Vorschau](#vorschau) · [Mediatheken](#mediatheken) · [Chat](#chat) · [Mappen](#mappen) · [Notfallmappe](#notfallmappe) · [Mediensammlungen](#mediensammlungen) · [Menüleiste & Start bei Anmeldung](#menüleiste--start-bei-anmeldung)
- [📄 Unterstützte Formate](#-unterstützte-formate)
- [⚙️ So funktioniert es](#%EF%B8%8F-so-funktioniert-es)
- [🔐 Daten & Datenschutz](#-daten--datenschutz)
- [🧹 Deinstallieren](#-deinstallieren)
- [🩺 Fehlerbehebung](#-fehlerbehebung)
- [🛠️ Entwicklung](#%EF%B8%8F-entwicklung)
- [🗺️ Roadmap](#%EF%B8%8F-roadmap)
- [📦 Veröffentlichung (für Maintainer)](#-veröffentlichung-für-maintainer)
- [📜 Lizenz](#-lizenz)

## ✨ Funktionen

| Funktion | Was dahintersteckt |
|---|---|
| 🔒 **100 % lokal** | Embeddings und Antworten kommen von deiner eigenen [Ollama](https://ollama.com)-Instanz. Keine Cloud, kein Konto, kein Tracking. |
| 📚 **13 Dateiformate und Bilder** | Text, Markdown, PDF, Word (inkl. altem `.doc`), RTF, PowerPoint, Excel, Pages, Keynote, Numbers, OpenDocument – gelesen mit **macOS-Bordmitteln**, ohne Parser von Drittanbietern. Text in **Bildern** und in Folien aus Bildern erkennt Apple Vision direkt auf dem Mac. Alle übrigen Dateien (z. B. ZIP, EPUB, Google-Verknüpfungen) findest du über ihren **Namen**. |
| 🧩 **Strukturbewusstes Chunking** | Absätze und Sätze bei Fließtext, ein Chunk pro Folie (inkl. Sprechernotizen), Zeilenblöcke mit wiederholter Kopfzeile bei Tabellen. |
| ⚡ **Inkrementeller & automatischer Sync** | Änderungsdatum, Größe und SHA-256-Hash – nur geänderte Inhalte werden neu eingebettet. Neue und geänderte Dateien werden im laufenden Betrieb erkannt und etwa 30 Sekunden nach der letzten Änderung abgeglichen. Verschobene, umbenannte und kopierte Dateien werden am Inhalt erkannt und ohne erneutes Einlesen übernommen; Mappen und Chat-Quellen folgen dem neuen Ort. Cloud-Platzhalter werden übersprungen, nie heruntergeladen. |
| 🔍 **Hybride Suche** | Dokumente nach Bedeutung **und** nach exakten Begriffen finden (Namen, Nummern, Abkürzungen) – auch sprachübergreifend. Relevanz, Fundstelle („Seite 4“, „Folie 2“), hervorgehobener Auszug, Plakette *„wörtlich“*, Änderungsdatum der Datei und **Im Finder anzeigen**. Filter nach Dateityp, Ordner und Zeitraum; **ähnliche Dokumente** per Rechtsklick. **Dateinamen** zählen mit (auch mit Tippfehlern), **identische Kopien** erscheinen als ein Eintrag – die lokale Kopie vorne. |
| 🎯 **Vorschau mit Sprung zur Fundstelle** | Seitenleiste in Suche und Chat: PDFs springen zur Seite und markieren die Suchbegriffe, Text-, Markdown-, Word-, RTF- und ODT-Dateien scrollen zur hervorgehobenen Passage. PowerPoint, Tabellen und iWork per Quick Look mit Fundstelle darüber. |
| 🎬 **Mediatheken** | Musik und Filme durchsuchbar machen – aus lokalen Ordnern oder von Netzlaufwerken (auch wenn sie gerade nicht eingebunden sind). Ein Eintrag je Album bzw. Film mit allen Fundorten, Cover, Titelliste, Sprachen der Tonspuren; abspielen in VLC. |
| 🎵 **Mediensammlungen** | Musik-Playlists und Filmsammlungen aus deinen Mediatheken – Songs, Alben oder Filme per Rechtsklick hinzufügen (oder eine Chat-Antwort als Playlist speichern), frei ordnen, in VLC am Stück abspielen, **exportieren** als M3U8, CSV oder PDF. |
| 💬 **Chat mit deinen Dokumenten** | Antworten auf Basis deiner Dateien mit **klickbaren Quellen** `[1]` – und ein ehrliches „nichts gefunden“ statt erfundener Antworten. Findet auch Dateien, deren Inhalt nicht gelesen wird, über ihren Namen und nennt auf Nachfrage alle Orte einer Datei. Chats bleiben gespeichert, lassen sich durchsuchen und anpinnen. |
| 💼 **Mappen** | Thema eingeben – MacCortex schlägt passende Dokumente vor, du entscheidest, was hineinkommt. Mappen bleiben gespeichert, lassen sich später aktualisieren und auf Wunsch auf bestimmte Ordner beschränken. Dazu eine Übersicht mit Kurzbeschreibungen und einer Zusammenfassung mit Quellenverweisen, geschrieben von deinem lokalen Modell und bearbeitbar. **Export** als verschlüsseltes Disk-Image oder ZIP (AES-256) oder unverschlüsselt, mit der Übersicht als PDF, HTML und Markdown. |
| 🆘 **Notfallmappe** | Wichtige persönliche Unterlagen nach Kategorien und Unterkategorien sammeln – mit Checkliste, Suchbereich je Kategorie und einer Notfall-Übersicht mit Anbieter, Nummern und Kontakten, die dein lokales Modell aus den Dokumenten übernimmt (nur wörtlich Belegtes) und du prüfst. **Export** verschlüsselt, mit Ordnern je Kategorie. |
| ⌨️ **Globaler Hotkey & Menüleiste** | Suche aus jeder App aufrufen (Standard <kbd>⌥</kbd> <kbd>Leertaste</kbd>), Menüleisten-Symbol, optional Start bei Anmeldung ohne Fenster. |
| 🤖 **Freie Modellwahl** | Jedes lokal installierte Ollama-Chat-Modell, per Dropdown. MacCortex startet Ollama bei Bedarf selbst. |

## 📋 Voraussetzungen

| | Minimum | Empfohlen |
|---|---|---|
| 💻 Mac | Apple Silicon (M1 oder neuer) | M2 Pro/Max oder neuer |
| 🍎 macOS | 14 Sonoma | aktuelle Version |
| 🧠 Arbeitsspeicher | 16 GB (mit kleinem Chat-Modell, ~8B) | 32 GB+ für 26B–27B-Chat-Modelle |
| 💾 Speicherplatz | ~2 GB (Embedding-Modell + App) | ~20 GB+ für ein großes Chat-Modell, plus ~4 KB je indexiertem Chunk |
| 🛠️ Werkzeuge | Xcode Command Line Tools (Swift 6) | Xcode |

## 🚀 Installation

> [!TIP]
> Alle Schritte laufen im **Terminal**. Die Befehle lassen sich einzeln kopieren.

### 1 · Entwicklerwerkzeuge

```bash
xcode-select --install
```

> Nur nötig, wenn du MacCortex selbst baust (Schritt 5, Variante B). Xcode ist bereits installiert? Dann diesen Schritt überspringen. Prüfen mit `swift --version` (Swift 6 oder neuer).

### 2 · Homebrew

Falls [Homebrew](https://brew.sh) noch fehlt:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

### 3 · Ollama

Die Ollama-App installieren und einmal starten:

```bash
brew install --cask ollama-app
```

```bash
open -a Ollama
```

> Alternativ Download über [ollama.com/download](https://ollama.com/download). MacCortex spricht Ollama über `http://localhost:11434` an und startet die Ollama-App bei Bedarf selbst.

### 4 · Modelle

Das **Embedding-Modell** (erforderlich – mehrsprachig, sehr gut für Deutsch und Englisch):

```bash
ollama pull bge-m3
```

Ein **Chat-Modell** deiner Wahl, zum Beispiel:

```bash
ollama pull gemma4:26b
```

> 💡 Große Modelle antworten besser, brauchen aber mehr Arbeitsspeicher. Mit 16 GB RAM lieber ein kleineres Modell aus der [Ollama-Bibliothek](https://ollama.com/library) wählen.

### 5 · MacCortex installieren

**Variante A – Download (DMG):** `MacCortex-<Version>.dmg` von der Seite [Releases](https://github.com/netlusche/MacCortex/releases) laden, öffnen und **MacCortex** auf **Programme** ziehen.

> [!IMPORTANT]
> MacCortex ist noch nicht mit einer Apple Developer ID signiert, deshalb blockiert macOS den ersten Start. MacCortex einmal öffnen, dann **Systemeinstellungen → Datenschutz & Sicherheit** aufrufen, nach unten scrollen, beim Hinweis zu MacCortex auf **Dennoch öffnen** klicken und bestätigen. Danach startet die App ganz normal.

**Variante B – selbst bauen:**

```bash
git clone https://github.com/netlusche/MacCortex.git
```

```bash
cd MacCortex
```

Einmalig eine Signatur-Identität einrichten – damit erkennt macOS MacCortex über Updates hinweg als dieselbe App (Ordnerzugriffe, Anmeldeobjekt, Schlüsselbund). **Empfohlen:** ein kostenloses **Apple-Development-Zertifikat** – in Xcode unter *Einstellungen → Accounts* mit deiner Apple-ID anmelden und bei deinem Team unter *Manage Certificates …* über „+“ *Apple Development* anlegen. Das Build-Skript nimmt es automatisch. Fehlt auf dem Mac das Zwischenzertifikat „Apple Worldwide Developer Relations – G3“ (von [apple.com/certificateauthority](https://www.apple.com/certificateauthority/)), lege es im Anmelde-Schlüsselbund ab:

```bash
security import ~/Downloads/AppleWWDRCAG3.cer -k ~/Library/Keychains/login.keychain-db
```

Ohne Apple-ID geht es mit einer lokalen Identität – dann fragt macOS nach jedem Neubau einmal nach dem Schlüsselbund (siehe [Fehlerbehebung](#-fehlerbehebung)):

```bash
scripts/create-signing-identity.sh
```

Bauen, installieren und starten – ersetzt eine vorhandene App in `/Applications` (z. B. aus dem DMG), sonst nach `~/Applications`:

```bash
scripts/build-app.sh --install --open
```

### 6 · Erster Start

1. 📁 **Übersicht → Ordner → „Ordner hinzufügen …“** – am besten mit einem kleinen Testordner beginnen.
2. ✅ Die Zugriffsabfrage von macOS für *Dokumente* / *iCloud Drive* bestätigen, falls sie erscheint.
3. ⏳ Die Indexierung startet automatisch; der Fortschritt steht in der Übersicht.
4. ⌨️ Den Kurzbefehl unter **Einstellungen → Allgemein** wählen.
5. 🌍 Optional: die Sprache unter **Einstellungen → Allgemein → Sprache** wählen (*Systemsprache*, *English* oder *Deutsch*) – sie gilt nach einem Neustart, den die Einstellungen gleich anbieten.

## 🧭 Benutzung

### Übersicht

| Karte | Inhalt |
|---|---|
| 🖥️ **Ollama** | Verbindungsstatus, Version, Embedding-Modell, installierte Modelle |
| 📚 **Wissensindex** | Dateien, Chunks, letzter Sync, Größe der Datenbank, Status des automatischen Abgleichs, Fortschritt mit Pause/Abbruch (bei großen Abgleichen mit Restzeit), Index zurücksetzen; darunter die Zahl weiterer Dateien, die nur über ihren Namen auffindbar sind |
| 📁 **Ordner** | Ordner ein-/ausschalten, hinzufügen oder entfernen (ausgeschaltete Ordner werden aus dem Index genommen) |
| ⚠️ **Hinweise** | Dateien mit Fehlern, ohne Text (z. B. Scans), nur in der Cloud oder zu groß |

### Tastenkürzel

| Kürzel | Aktion |
|---|---|
| <kbd>⌥</kbd> <kbd>Leertaste</kbd> *(einstellbar)* | Suche aus jeder App aufrufen / MacCortex ausblenden |
| <kbd>↓</kbd> <kbd>↑</kbd> | Vom Suchfeld in die Treffer / zwischen Treffern wechseln |
| <kbd>Leertaste</kbd> | Vorschau des ausgewählten Treffers ein-/ausblenden |
| <kbd>⌘</kbd> <kbd>Y</kbd> | Große Vorschau (Suche, Chat, Mappen); darin <kbd>←</kbd> <kbd>→</kbd> blättern, <kbd>esc</kbd> oder <kbd>Leertaste</kbd> schließt |
| <kbd>↩</kbd> oder Doppelklick | Dokument öffnen |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Dokument im Finder zeigen |
| <kbd>esc</kbd> | Suche leeren |
| <kbd>↩</kbd> / <kbd>⇧</kbd> <kbd>↩</kbd> | Chat: senden / neue Zeile |
| <kbd>⌫</kbd> | Chat-Verlauf: ausgewählte Chats löschen (mit Rückfrage) |
| <kbd>⌘</kbd> <kbd>,</kbd> | Einstellungen |

### Suchfilter

- Unter dem Suchfeld stehen drei ruhige Kapseln: **Alle Typen**, **Alle Ordner** und **Jederzeit**. Ein gewählter Filter färbt die Kapsel blau; ✕ hebt ihn wieder auf. Filter gelten für jede weitere Suche, solange MacCortex läuft.
- **Dateityp:** PDF, Textdokumente (Word, Pages, OpenDocument, RTF), Notizen & Text (Markdown, Text), Präsentationen (PowerPoint, Keynote), Tabellen (Excel, Numbers, OpenDocument), **Bilder** (JPEG, PNG, HEIC …) sowie **Filme** und **Musik** aus den Mediatheken – nur Typen, die im Index vorkommen.
- **Ordner:** einer der eingelesenen Ordner, ein zuletzt benutzter Ordner (gemeinsam mit dem Chat) oder *Ordner wählen …*. Auch ein übergeordneter Ordner, der eingelesene Ordner enthält, geht (z. B. der Benutzerordner); Ordner außerhalb des Index werden nicht übernommen, ein Hinweis sagt das. Rechtsklick auf einen Treffer → **Nur in diesem Ordner suchen**. Sind mehrere Ordner gewählt, listet das Menü sie auf: Jeder lässt sich aus der Auswahl entfernen oder zum einzigen machen. Unten wird aus *Ordner wählen …* **Ordner hinzufügen …**, sobald Ordner gewählt sind – das ergänzt die Auswahl. Auch die **Mediatheken** und Ordner darin stehen zur Wahl; ein Album oder Film passt, wenn irgendeine seiner Fassungen im Ordner liegt (z. B. `Music/Depeche Mode` als Künstlerfilter).
- **Zeitraum:** letzte 7 Tage, 30 Tage, 12 Monate, dieses Jahr, letztes Jahr oder *Eigener Zeitraum …* – nach dem **Änderungsdatum** der Datei (Kopieren oder Verschieben kann es ändern), nicht nach einem Datum im Dokument. Bei Alben und Filmen zählt, wann sie in die Sammlung kamen (Datum der ältesten Fassung) – nicht das Erscheinungsjahr; das findet die Suche (z. B. „1983“).
- Passt nichts, holt **Filter entfernen** alle Treffer zurück. Vorschau und große Vorschau zeigen die gefilterten Treffer.

### Dateinamen und Kopien

- **Dateinamen:** Die Suche vergleicht deine Wörter auch mit den Dateinamen – Groß-/Kleinschreibung und Umlaute egal, kurze Teile wie „II“ zählen mit. Ein passender Name gibt Pluspunkte; ganz nach oben rücken höchstens zwei Dateien und nur bei einer klaren Namenssuche: mindestens zwei Wörter, alle im Namen, und sie decken den Großteil des Namens ab (Plakette *Dateiname*). Bei „Rechnung“ entscheidet weiter der Inhalt.
- **Tippfehler:** Kommt ein Wort in keinem Dateinamen vor, werden kleine Tippfehler toleriert („Sheat“ → „Sheet“, „Kanbn“ → „Kanban“) – ab 5 Buchstaben einer, ab 9 zwei. Richtig geschriebene Wörter bleiben genau: „Vertrag“ findet keinen „Vortrag“.
- **Dateien ohne gelesenen Inhalt** – Bilder ohne Text, Dateien nur in der Cloud oder über der Größengrenze, Archive, E-Books, HTML, Google-Verknüpfungen – findest du über ihren Namen. Die Zeile sagt *Nur der Dateiname wird durchsucht*; die Vorschau zeigt die Datei per Quick Look, Dateien nur in der Cloud werden dafür nicht heruntergeladen. Technische Dateien (Schriften, Datenbanken, Caches) bleiben außen vor.
- **Identische Kopien** (gleicher Inhalt an mehreren Orten) erscheinen als **ein** Eintrag mit *Auch an N weiteren Orten* zum Aufklappen; ein Klick zeigt die Kopie im Finder. Vorne steht immer die **lokale** Kopie – vor iCloud Drive und Cloud-Anbietern (Google Drive, OneDrive …), diese vor Laufwerken unter `/Volumes`; bei mehreren lokalen Kopien die mit dem kürzeren Pfad. Das gilt auch für *Ähnliche Dokumente*, die Quellen im Chat und neue Vorschläge in Mappen.

### Ähnliche Dokumente

- Rechtsklick auf einen Treffer der Suche, eine Quelle im Chat oder ein Dokument in einer Mappe → **Ähnliche Dokumente** – oder der gleichnamige Knopf oben in der Vorschau. Die Suche zeigt dann inhaltlich verwandte Dokumente – andere Fassungen, dieselbe Dokumentart aus anderen Jahren, Material zum Thema –, im Suchfeld steht „Ähnlich wie …“ als Kapsel. Das Ausgangsdokument bleibt oben stehen, markiert als *Ausgangsdokument* und in der Vorschau geöffnet.
- Funktioniert ohne Ollama, nur mit den gespeicherten Vektoren (etwa 0,2–0,3 s). Identische Kopien des Dokuments bleiben weg, gleiche Inhalte erscheinen einmal – mit ihren weiteren Orten. Die Filter gelten auch hier.
- ✕ an der Kapsel oder <kbd>esc</kbd> führt zurück zur vorigen Suche mit Treffern und Auswahl; Tippen startet eine neue Suche.

### Mediatheken

- **Übersicht → Mediatheken → Mediathek hinzufügen …**: Ordner wählen, dann Name, Inhalt (Musik oder Filme) und bei Filmen die Sprache, falls der Ordner einheitlich ist – **Originalfassung**, Deutsch oder Englisch. Erwarteter Aufbau: Musik `Künstler/Album/Titel`, Filme `Titel (Jahr).mp4` oder ein Ordner je Film.
- MacCortex **liest nur** – je Album die Dateiliste und die Tags eines Titels, bei Filmen Dauer, Auflösung und die Sprachen der Tonspuren und Untertitel (mp4/m4v – viele Dateien geben die Sprache ihrer Tonspur allerdings nicht an; dann gilt die Sprache der Mediathek, sonst „unbekannt“). Geänderte Alben erkennt der Abgleich am Datum ihres Ordners; nichts wird gehasht oder vollständig gelesen – wichtig für langsame Netzlaufwerke.
- **Ein Eintrag je Album bzw. Film** – auch wenn er in mehreren Mediatheken liegt (z. B. `Music` und `Music_Lossless`, englische und deutsche Fassung). Die Trefferzeile zeigt den bevorzugten Fundort und „auch in: …“, die Vorschau alle Fassungen mit Format, Sprachen und Größe. Bei Musik steht die verlustfreie Fassung zuerst, bei Filmen die nach **Einstellungen → Mediatheken → Bevorzugte Filmfassung** (Originalfassung, Deutsch oder Englisch). Ein Sprachwort in der Suche gilt nur für diese Suche: „Control deutsch“ zeigt und spielt die deutsche Fassung, „Alien original“ die Originalfassung.
- **Netzlaufwerke:** Ist eins nicht eingebunden, bleibt alles durchsuchbar und nichts wird gelöscht; die Mediathek zeigt *Nicht verbunden* mit **Verbinden** (über den Schlüsselbund bzw. die Anmeldung von macOS). Abgeglichen wird beim Einbinden, beim Start (wenn der letzte Abgleich über 12 Stunden her ist) und per **Jetzt abgleichen**. Läuft gerade ein Dokumentabgleich, wartet der Medienabgleich.
- **Suche:** Passt die Suche genau auf einen Titel, Künstler oder Liedtitel, steht der Eintrag oben (Marke *Titel*). Trifft sie einen Liedtitel, zeigt die Zeile ihn mit ♪ – ein Klick spielt genau diesen Titel.
- **Abspielen:** Doppelklick, ▶︎, Rechtsklick oder die Vorschau – in **VLC** (Album als Playlist, mehrteilige Filme mit allen Teilen), ohne VLC im QuickTime Player. In der Vorschau lässt sich jeder Titel und jede Fassung einzeln abspielen.
- 🎞️ **Filmangaben von TMDb** (optional): *Einstellungen → Filmangaben von TMDb* einschalten und einen kostenlosen [TMDb-Schlüssel](https://www.themoviedb.org/settings/api) eintragen (gespeichert im Schlüsselbund). Dann lädt MacCortex je Film Genres, Inhalt, Poster, Laufzeit, Bewertung, Originaltitel und **Originalsprache**, Regie und Hauptdarsteller – deutsch und englisch betitelte Fassungen („Alien“, „Alien – Das unheimliche Wesen …“) werden **ein** Eintrag, und die Suche findet Filme auch über Darsteller oder den Titel in der anderen Sprache. Unsichere Treffer und Filme, die TMDb nicht gefunden hat, stehen in der Karte unter *Filme prüfen* – Vorschlag bestätigen, den richtigen Film suchen oder ohne Angaben lassen; ein falscher Film lässt sich in der Vorschau korrigieren (*Falscher Film? Anderen wählen …*). An TMDb gehen nur Titel und Jahr. Für den Schlüssel brauchst du ein kostenloses TMDb-Konto. **Ohne Schlüssel** erkennt MacCortex Filme an ihren Dateinamen – durchsuchbar und abspielbar, nur ohne Poster, Genres und Inhalt; Filmfragen im Chat nach Genre oder Personen brauchen die Angaben von TMDb.
- **Ähnliche Dokumente** zu einem Album zeigt nur Alben, zu einem Film nur Filme.
- Alben und Filme gehören nicht in Mappen – dafür gibt es die [Mediensammlungen](#mediensammlungen).
- 🎧 **Musik im Chat:** Fragen wie „Schlag mir die 3 empfehlenswertesten Heavy-Metal-Alben vor“, „Was habe ich von Depeche Mode?“, „Welche Singles habe ich?“ oder „Welche Songs von The Smiths empfiehlst du mir?“ beantwortet der Chat aus deiner **ganzen** Sammlung – in der Sprache deiner Frage. Er sammelt passende Alben nach Genre, Künstler, Jahrzehnt oder Art (Sampler, Best-ofs, Singles), das Modell wählt daraus einige mit kurzer Begründung – nur, was du hast. Fragst du nach **Songs**, empfiehlt es einzelne Titel aus den Titellisten. Unter der Antwort stehen die Alben bzw. Songs mit Cover und ▶︎ (die ersten 8, der Rest über *Alle anzeigen*); ein Klick zeigt das Album in der Vorschau, den Song markiert. **Als Playlist speichern** legt sie in eine [Mediensammlung](#mediensammlungen). Folgefragen wie „Noch andere?“ oder „Kannst du alle auflisten?“ behalten den Wunsch.
- 🎬 **Filme im Chat** (mit den Filmangaben von TMDb): Fragen wie „Welche Science-Fiction-Filme habe ich?“, „Filme von Kubrick“, „Empfiehl mir einen guten Kriegsfilm“ oder „Ich möchte heute Abend was Düsteres schauen“ beantwortet der Chat aus deiner **ganzen** Filmsammlung – nach Genre, Regie oder Besetzung, Jahrzehnt, Bewertung („die besten“, „klassisch“) oder Stimmung („lustig“, „düster“, „gemütlich“). Mit *schauen* oder *Film* in der Frage ist klar, dass Filme gemeint sind; eine Frage wie „Welche Krimis habe ich?“ beantwortet der Chat aus deinen Dokumenten (es könnten Bücher sein), darunter steht **Stattdessen in deinen Filmen suchen**. Die Filme erscheinen mit Poster und ▶︎; **Als Filmsammlung speichern** legt sie in eine [Mediensammlung](#mediensammlungen). Auch in anderen Antworten stehen Alben und Filme unter den Quellen mit Cover bzw. Poster und ▶︎.

### Vorschau

- Ein Treffer in der Suche oder eine Quelle im Chat öffnet rechts die **Vorschau** – ohne die App zu verlassen.
- **PDF:** Sprung zur Seite der Fundstelle, Suchbegriffe gelb markiert. Bei Seiten, die überwiegend Bild oder Scan sind, wird die Seite angezeigt, Begriffe lassen sich dort aber nicht markieren.
- **Text, Markdown, Word, RTF, ODT:** das Dokument wie auf Papier, gescrollt zur hellblau hinterlegten Passage.
- **PowerPoint, Excel, Pages, Keynote, Numbers:** Quick Look ab Dokumentanfang – ein Sprung zur Folie bzw. Zeile ist dort technisch nicht möglich; Fundstelle und Auszug stehen darüber.
- **Bilder:** Quick Look, darüber der erkannte Text. Dateien, die nur über ihren Namen bekannt sind, zeigt Quick Look ohne Fundstelle; liegen sie nur in der Cloud, steht dort ein Hinweis, statt sie herunterzuladen.
- In der Suche zeigt ein Klick auf eine der „weiteren Stellen“ genau diese Stelle.
- 🔎 **Große Vorschau:** Knopf *Vergrößern* oben in der Vorschau, Doppelklick auf ihren Kopf oder <kbd>⌘</kbd> <kbd>Y</kbd> – das Dokument erscheint groß über der App, Texte als gut lesbare Papierspalte. Oben stehen *Öffnen*, *Im Finder anzeigen* und (in Suche und Chat) *Zu einer Mappe hinzufügen*; mit ‹ › bzw. <kbd>←</kbd> <kbd>→</kbd> blätterst du durch die Treffer, die Fundstellen einer Antwort oder die Dokumente einer Mappe – die Auswahl dahinter wandert mit. <kbd>esc</kbd>, <kbd>Leertaste</kbd>, ✕ oder ein Klick daneben schließt sie.

### Chat

- Antworten stützen sich **ausschließlich** auf bis zu 8 passende Stellen aus deinen Dokumenten.
- Jede Aussage trägt einen Verweis wie `[1]` – ein Klick zeigt die Stelle in der Vorschau-Seitenleiste; „Öffnen“ und „Im Finder anzeigen“ gibt es im Kontextmenü der Quelle.
- Quellen sind nach Datei gruppiert, zitierte Stellen hervorgehoben.
- 🖼️ **Dateien über ihren Namen:** Passt der Name einer Datei, deren Inhalt nicht gelesen wird (Bild ohne Text, nur in der Cloud, E-Book, ZIP …), klar zur Frage, nimmt der Chat sie mit – „Habe ich das Buch Die drei Fragezeichen und der schwarze Skorpion?“ findet so das E-Book. Die Antwort nennt die Datei und sagt, dass ihr Inhalt unbekannt ist; in den Quellen steht der Grund darunter.
- 📍 **Kopien:** Liegt eine Quelle an mehreren Orten, steht *Auch an N weiteren Orten* darunter. Fragst du, wo etwas liegt („Wo liegt überall das PSM II Cheat Sheet?“), nennt die Antwort alle Orte.
- Findet sich nichts Passendes, sagt MacCortex das – **ohne** das Sprachmodell aufzurufen.
- 💬 **Folgefragen** („Und 1900?“, „Fass das zusammen“, „Wann habe ich sie abgegeben?“) behalten den Bezug zur vorigen Frage: Gesucht wird mit der Vorfrage, und die in der vorigen Antwort zitierten Quellen stehen vorn – im Quellenkasten steht dann „mit Bezug auf die vorige Frage“. Bringt eine Frage ein neues Thema mit („Wo liegt die Sparrenburg?“ nach einer Frage zu Scrum), sucht MacCortex nur danach. Entschieden wird ohne zusätzlichen Modellaufruf: Steht das Neue in keinem Dokument zusammen mit dem vorigen Thema, ist es ein neues Thema.
- 📤 **Chat exportieren:** Teilen-Symbol oben in der Chat-Leiste oder Rechtsklick auf einen Chat im Verlauf → *Als Markdown exportieren …* bzw. *Als PDF exportieren …*. Die Datei enthält Fragen und Antworten und je Antwort die zitierten Quellen mit Fundstelle und Ordner – Ordner wie in der App ab dem eingelesenen Ordner, ohne vollständige Pfade. Im PDF springen die Verweise [1] zur Quelle darunter. Alben und Filme erscheinen mit Titel – im PDF mit Cover bzw. Poster – statt mit Pfad.
- 📂 **Ordnerfragen:** Jede Quelle zeigt den Ordner, in dem sie liegt. Fragst du, wo etwas liegt oder welche Ordner zu einem Thema gehören („Wo finde ich alles zu meiner Steuer?“, „Welche Ordner brauche ich für eine Notfallmappe?“), bekommt der Chat eine Übersicht passender Ordner: gezählt aus vielen Suchtreffern und abgeglichen mit den Ordnernamen, zusammengefasst auf den obersten Ordner, der das Thema trägt, Kopien in anderen Ordnern weggelassen. Die Antwort nennt nur diese Ordner, mit Verweisen wie `[O1]`; ein Klick öffnet den Ordner im Finder. „Wo liegt die Sparrenburg?“ bleibt eine normale Frage an deine Dokumente.
- 💼 **Chat auf eine Mappe oder Ordner beschränken:** Der Bereich links im Eingabefeld zeigt, was der Chat durchsucht – anfangs *Alle Dokumente*. Wähle eine Mappe, *Ordner wählen …* (auch ein übergeordneter Ordner eingelesener Ordner) oder einen zuletzt benutzten Bereich; ✕ durchsucht wieder alles. Einen Ordnerbereich bearbeitest du im selben Menü: einzelne Ordner entfernen, nur einen behalten oder **Ordner hinzufügen …**. Der Bereich wird mit dem Chat gespeichert und gilt ab der nächsten Frage; eine dezente Zeile im Verlauf zeigt den Wechsel („Ab hier: nur …“). Abkürzungen: **Im Chat fragen** in einer Mappe öffnet einen neuen Chat nur mit ihren Dokumenten, **Nur hier weiterfragen** an einem Ordner in einer Antwort beschränkt den Chat auf diesen Ordner. Passt nichts, sagt die Antwort das für den Bereich („Dazu finde ich in … nichts.“). Ein neuer Chat beginnt immer mit allen Dokumenten.

**Chat-Verlauf** – Spalte links, ein- und ausblendbar über *Verlauf* in der Symbolleiste:

- 🗂️ Chats werden automatisch gespeichert, sobald du die erste Frage stellst; der Titel ist die erste Frage. Beim Start beginnt MacCortex mit einem leeren Chat.
- 🔎 Das Suchfeld durchsucht Titel, Fragen und Antworten (Groß-/Kleinschreibung und Umlaute egal).
- 📌 Angepinnte Chats stehen oben, die übrigen nach *Heute*, *Gestern*, *Letzte 7 Tage*, *Älter*. Über „⋯“ oder Rechtsklick: anpinnen, umbenennen, löschen.
- ⌘-/⇧-Klick wählt mehrere Chats aus, um sie gemeinsam anzupinnen oder zu löschen.
- ⏳ Eine Antwort läuft weiter, wenn du den Chat wechselst; ein Hinweis führt zurück. Es läuft immer nur eine Antwort zur Zeit.
- Alte Antworten bleiben samt Quellen lesbar – auch wenn sich der Index ändert oder eine Datei verschoben wurde.
- ⚙️ *Einstellungen → Chat-Verlauf*: Speichern ausschalten (vorhandene Chats bleiben) oder alle Chats löschen – wahlweise ohne die angepinnten.

### Mappen

Eine Mappe sammelt die Dokumente zu einem Thema, z. B. „Agiles Projektmanagement“.

- ➕ **Anlegen:** *Mappen* → **+** (<kbd>⌘</kbd> <kbd>N</kbd>), Thema und optional einen Namen eingeben. MacCortex durchsucht deinen Index nach Bedeutung und nach Stichwörtern und listet Vorschläge auf.
- 📁 **Suchbereich:** beim Anlegen oder Bearbeiten *Alle Ordner im Index* oder *Nur bestimmte Ordner* (samt Unterordnern) – z. B. nur „Finanzen“. Wählbar sind Ordner, die im Index liegen. In der Mappe steht dann „Durchsucht nur: …“.
- ✅ **Prüfen:** Reiter *Vorschläge* · *In der Mappe* · *Ausgeschlossen*. <kbd>↩</kbd> nimmt auf, <kbd>⌫</kbd> schließt aus, <kbd>Leertaste</kbd> zeigt die Vorschau; Mehrfachauswahl ist möglich. Identische Kopien erscheinen nur einmal; ganze Ordner lassen sich über das Kontextmenü aus den Vorschlägen ausblenden.
- ➕ **Aus Suche und Chat hinzufügen:** Rechtsklick auf einen Treffer der Suche oder eine Quelle im Chat → *Zu einer Mappe hinzufügen* → Mappe wählen; bei einer Notfallmappe auch Kategorie und Unterkategorie, oder *Neue Kategorie …* / *Neue Unterkategorie …* (der Name dient bei der nächsten Aktualisierung auch als Suchbegriff). Ein Häkchen zeigt, wo das Dokument schon liegt. Dasselbe Menü steckt im Mappen-Symbol oben in der Vorschau. Ein Hinweis bestätigt es, mit *Öffnen* und *Rückgängig*; er bleibt bis zur nächsten Suche oder Frage stehen. War das Dokument ein Vorschlag oder ausgeschlossen, wird es aufgenommen; identische Kopien werden erkannt. In der Mappe trägt es die Marke *Selbst hinzugefügt*, solange die Suche der Mappe es nicht selbst findet; beim Aktualisieren bleibt es erhalten.
- 🔄 **Aktualisieren** findet neue passende Dokumente und markiert sie als neu – deine Entscheidungen bleiben erhalten, auch wenn du das Thema änderst.
- ⋯ **Aktionen:** Der ⋯-Knopf neben jeder Mappe (oder ein Rechtsklick) bietet Aktualisieren, Bearbeiten und Löschen. Beim Löschen einer Mappe bleiben deine Dateien unberührt.
- 📝 **Übersicht** (Umschalter *Dokumente | Übersicht*): Kurzbeschreibungen je Dokument und eine Zusammenfassung des Themas mit klickbaren Quellenverweisen `[1]`, auf Knopfdruck geschrieben von deinem lokalen Chat-Modell. Prüfe und bearbeite sie, bevor du eine Mappe weitergibst; deine eigenen Texte werden nie überschrieben. Die Zusammenfassung lässt sich weglassen.
- 📄 **Als PDF ansehen:** die Übersicht als A4-PDF, so wie sie später im Export liegt – in „Vorschau“ öffnen zum Drucken oder Sichern.
- 📦 **Exportieren …** (in der Übersicht oder im ⋯-Menü): eine Datei mit der Übersicht (`Übersicht.pdf`, `.html`, `.md`) und einem Ordner `Dokumente` mit Kopien der Dokumente – benannt in der Sprache der Oberfläche (englisch: `Overview`, `Documents`). Dokumente, die es nicht mehr gibt, werden weggelassen und vorher angezeigt.

| Format | Sicherheit | Der Empfänger öffnet es … |
|---|---|---|
| 🔒 Verschlüsseltes Disk-Image (`.dmg`) – *empfohlen* | hoch (AES-256), auch Dateinamen verborgen | auf dem Mac per Doppelklick, dann Passwort |
| 🔒 ZIP mit AES-256 | hoch (AES-256), Dateinamen sichtbar | mit 7-Zip (Windows) oder Keka (Mac) |
| ⚠️ ZIP, klassisch verschlüsselt | gering (ZipCrypto) – schützt nur vor neugierigen Blicken | fast überall per Doppelklick, dann Passwort |
| 🔓 ZIP ohne Verschlüsselung | keine | überall per Doppelklick |

MacCortex speichert das Passwort nie – gib es dem Empfänger auf einem anderen Weg als die Datei.

### Notfallmappe

Eine Notfallmappe sammelt, was Angehörige im Ernstfall brauchen – Versicherungen, Verträge, Konten, Vollmachten.

- 🆘 **Anlegen:** *Mappen* → **+** → *Neue Notfallmappe …*. Zehn Kategorien sind vorgegeben (Versicherungen mit Unterkategorien wie Haftpflicht oder Hausrat & Wohngebäude, Immobilie & Kredite, Steuern, Bank, Rente …). Bei englischer Oberfläche sind die vorgegebenen Suchbegriffe englisch **und** deutsch, damit auch deutsche Unterlagen gefunden werden. Abhaken, was zutrifft, Suchbegriffe anpassen, eigene Kategorien und Unterkategorien hinzufügen. Vorhandene Notfallmappen behalten ihre Kategorienamen, wenn du die Sprache wechselst.
- 📁 **Suchbereich je Kategorie:** Jede Kategorie und Unterkategorie sucht standardmäßig wie die Mappe – oder nur in bestimmten Ordnern, z. B. „Finanzen/Versicherungen/Haftpflicht“. Ein eigener Bereich ersetzt den übergeordneten.
- ✅ **Checkliste:** der Stand je Kategorie auf einen Blick, Unterkategorien zum Aufklappen; *Trifft nicht zu* blendet Vorschläge aus. Per Rechtsklick ordnest du Dokumente einer anderen Kategorie zu – das bleibt auch nach dem Aktualisieren.
- 📝 **Übersicht:** Auf Knopfdruck liest dein lokales Modell Anbieter, Vertrags- und Kundennummer, Kontakt, Beitrag und Kündigungsfrist aus den aufgenommenen Dokumenten. Nummern, Kontakt und Beträge werden nur übernommen, wenn sie wörtlich im Dokument stehen. Automatisch übernommene Einträge sind *nicht geprüft*, bis du sie abhakst; bearbeitete oder geprüfte Einträge werden nie überschrieben. Dazu eigene Einträge (z. B. Hausarzt) und *Wichtige Hinweise*.
- 📦 **Exportieren …:** nur verschlüsselt (Disk-Image oder ZIP). Die Dokumente liegen in nummerierten Ordnern je Kategorie (`Dokumente/01 Versicherungen/01 Haftpflicht/…`); die Notfall-Übersicht (PDF, HTML, Markdown) verlinkt dorthin, markiert ungeprüfte Angaben und nennt Kategorien ohne Unterlagen.

> [!IMPORTANT]
> Die Notfallmappe ist eine Sammelhilfe, keine Rechtsberatung. Automatisch übernommene Angaben können falsch zugeordnet sein (z. B. die E-Mail eines Maklers statt der Versicherung) – bitte prüfen.

### Mediensammlungen

Musik-Playlists und Filmsammlungen aus deinen Mediatheken – Musik und Filme werden nie gemischt.

- 🎵 **Anlegen:** *Mediensammlungen* → **+** → *Neue Musik-Playlist …* (<kbd>⌘</kbd> <kbd>N</kbd>) oder *Neue Filmsammlung …*.
- ➕ **Hinzufügen:** Rechtsklick auf ein Album in der Suche, auf einen Titel in der Titelliste der Vorschau oder auf eine Song- bzw. Albumzeile im Chat → *Song zu einer Playlist hinzufügen* bzw. *Album zu einer Playlist hinzufügen*; bei Filmen *Zu einer Filmsammlung hinzufügen*. Dasselbe bietet das Symbol oben in der Vorschau eines Albums oder Films. Ein Album kommt als seine Songs hinein. Ein Häkchen zeigt, was schon drin ist – ein erneuter Klick nimmt es heraus; „(3 von 10)“ heißt, nur einige Songs eines Albums sind drin, ein Klick ergänzt den Rest. *Neue Playlist …* im Menü legt eine an und fügt gleich hinzu.
- 💬 **Aus dem Chat:** **Als Playlist speichern** über den Songs bzw. Alben einer Musik-Antwort – die Frage ist als Name vorgeschlagen.
- ↕️ **Ordnen & abspielen:** Songs frei per Ziehen ordnen, <kbd>⌫</kbd> entfernt; Doppelklick oder ▶︎ spielt, **Alle abspielen** spielt die ganze Playlist in VLC. Ein Klick zeigt Album bzw. Film in der Vorschau, Songs markiert. Einträge, die nicht mehr in deinen Mediatheken sind, bleiben ausgegraut in der Liste.
- 📤 **Exportieren …** (⋯-Menü): **M3U8** (für VLC und andere Player – die Pfade zeigen auf deine Mediatheken), **CSV** (Tabelle für Excel, Numbers oder LibreOffice) oder **PDF** mit Covern bzw. Postern, ohne Dateipfade.

### Menüleiste & Start bei Anmeldung

- 🧠 Das Menüleisten-Symbol bietet Status, Suche, Chat, Sync und Einstellungen. Fenster schließen beendet MacCortex nicht.
- 🔁 **Beim Anmelden starten** (Einstellungen → Allgemein): MacCortex startet still – **kein Fenster, kein Ollama-Start**. Synchronisiert wird nur, wenn Ollama schon läuft; sonst wird der Abgleich vorgemerkt und nachgeholt, sobald Ollama läuft (gestartet wird es erst, wenn du suchst oder chattest).
- 🔄 **Automatischer Abgleich** (Einstellungen → Indexierung, standardmäßig an): Solange MacCortex läuft, werden Änderungen in den eingelesenen Ordnern etwa 30 Sekunden nach der letzten Änderung übernommen (bei Dauerbetrieb spätestens nach 5 Minuten). Ollama startet dafür nie von selbst – der Abgleich wartet, bis es läuft, und ebenso, solange der Stromsparmodus an ist. Ab 200 neuen oder geänderten Dateien erscheint in Übersicht und Suche ein Hinweis mit grober Restzeit, Anhalten und Abbrechen.
- 🧷 Das Dock-Symbol lässt sich in den Einstellungen ausblenden.

## 📄 Unterstützte Formate

| Format | Endungen | Gelesen mit | Erhaltene Struktur |
|---|---|---|---|
| 📝 Text & Markdown | `.txt` `.md` | Foundation (UTF-8 / Windows-1252) | Markdown-Überschriften |
| 📕 PDF | `.pdf` | PDFKit · **Vision-OCR** für gescannte Seiten | Seiten |
| 📘 Word | `.docx` `.doc` | AppKit / TextKit | Absätze |
| 📄 Rich Text | `.rtf` | AppKit / TextKit | Absätze |
| 📙 OpenDocument Text | `.odt` | AppKit / TextKit | Absätze |
| 📊 PowerPoint | `.pptx` | Eigener ZIP- + XML-Leser · **Vision-OCR** für Folien aus Bildern | Folien & Sprechernotizen |
| 📈 Excel | `.xlsx` | Eigener ZIP- + XML-Leser | Blätter, Zeilen, Kopfzeile |
| 📈 OpenDocument Tabelle | `.ods` | Eigener ZIP- + XML-Leser | Blätter, Zeilen, Kopfzeile |
| 🍏 Pages · Keynote · Numbers | `.pages` `.key` `.numbers` | Spotlight-Importer (`mdimport`) | Reiner Text |
| 🖼️ Bilder | `.jpg` `.jpeg` `.png` `.heic` `.heif` `.tif` `.tiff` `.webp` `.gif` `.bmp` | **Vision-OCR** (abschaltbar) | Erkannter Text |

Alle übrigen Dateien in den Ordnern sind über ihren **Namen** auffindbar – ohne technische Dateien wie Schriften, Datenbanken und Caches.

> [!IMPORTANT]
> **Bekannte Grenzen:** Gescannte Seiten werden mit Apple Vision direkt auf dem Mac erkannt (Deutsch & Englisch bevorzugt, bis zu 150 OCR-Seiten pro PDF) – Handschrift und schlechte Scans können Fehler enthalten. Das gilt auch für Bilder und Folien aus Bildern; Fotos ohne Text und Bilder nur in der Cloud bleiben über ihren Namen auffindbar. Die Texterkennung für Bilder lässt sich unter *Einstellungen → Indexierung → Text in Bildern erkennen* ausschalten. Datumsangaben aus Excel erscheinen als Zahl. iWork-Dokumente werden ohne Folien-/Blattstruktur indexiert. Dateien über 50 MB (einstellbar) werden übersprungen.

## ⚙️ So funktioniert es

```mermaid
flowchart TB
    A["📁 Ordner"] --> B["🔎 Scanner<br/>Datum · Größe · SHA-256"]
    B --> C["📄 Extraktion<br/>PDFKit · TextKit · XML · Spotlight · Vision"]
    C --> D["✂️ Chunking<br/>~1.000 Zeichen · Überlappung"]
    D --> E["🧮 Embeddings<br/>bge-m3 über Ollama"]
    E --> F[("🗄️ SQLite-Index")]
    F --> G["⚡ Hybride Suche<br/>Vektoren + FTS5-Stichwörter"]
    G --> H["🔍 Suchtreffer"]
    G --> I["💬 RAG-Chat<br/>Ollama-Chat-Modell"]
```

- **Scanner** – durchläuft die aktiven Ordner und überspringt versteckte Dateien, Office-Sperrdateien, ausgeschlossene Ordner (`node_modules`, `DerivedData`, `.Trash` …) sowie Cloud-Platzhalter (iCloud, Google Drive, OneDrive). Bilder werden per Texterkennung gelesen; alle übrigen Dateien kommen nur mit ihrem Namen in den Index.
- **Änderungserkennung** – Datum und Größe unverändert → übersprungen; geändert → Hash-Prüfung; gleicher Hash → nur Metadaten aktualisiert.
- **Versionierte Verarbeitung** – jedes Format hat einen Verarbeitungsstand. Wird die Extraktion verbessert (z. B. OCR), werden betroffene Dateien automatisch neu extrahiert – neu eingebettet aber nur, wenn sich ihr Inhalt tatsächlich ändert.
- **Index** – eine SQLite-Datei mit Dateien, Chunks und Float32-Embeddings; jede Datei wird atomar geschrieben.
- **Suche** – exakte Cosinus-Ähnlichkeit im Arbeitsspeicher (Accelerate) **plus** SQLite-FTS5-Stichwortsuche, zusammengeführt per Reciprocal Rank Fusion. Rein semantische Treffer brauchen eine Mindestrelevanz; Treffer, die die Suchbegriffe wörtlich enthalten, bleiben immer erhalten. Dazu kommt der Dateiname als dritte Rangliste; identische Kopien werden zu einem Eintrag. Tipp: Exakte Wortfolgen in Anführungszeichen setzen.
- **Chat** – die besten Stellen werden zu nummerierten Quellen in einem strengen System-Prompt; die Antwort wird von Ollama gestreamt.

<details>
<summary>📁 Projektstruktur</summary>

```
MacCortex/
├─ Package.swift                 Swift Package (macOS 14+, keine externen Abhängigkeiten)
├─ Sources/CArchive/             Deklarationen für die in macOS eingebaute libarchive (ZIP-Export)
├─ Resources/Info.plist          Bundle-Infos & Texte der Zugriffsabfragen
├─ scripts/
│  ├─ build-app.sh               Bauen, signieren, installieren
│  └─ create-signing-identity.sh Lokale Signatur-Identität
├─ Sources/MacCortex/
│  ├─ App/                       Einstieg, Einstellungen, Hotkey, Menüleiste, Anmeldeobjekt
│  ├─ Services/
│  │  ├─ Ollama/                 HTTP-Client, Modelle, Launcher
│  │  ├─ Ingestion/              Scanner, Änderungserkennung, Chunker, Pipeline
│  │  │  └─ Extraction/          PDF-, TextKit-, ZIP/XML-, Spotlight-Extraktoren
│  │  ├─ Storage/                SQLite-Wrapper & Index
│  │  ├─ Search/                 Vektorindex & Suche
│  │  ├─ Chat/                   Quellenauswahl, Prompt & Verlauf
│  │  └─ Collections/            Mappen: Speicher, Vorschläge, Texte, Übersicht (HTML · Markdown · PDF), Export
│  ├─ ViewModels/                Beobachtbare Controller
│  └─ Views/                     SwiftUI (Übersicht, Suche, Chat, Mappen, Einstellungen)
└─ Tests/MacCortexTests/         Unit- & optionale Integrationstests
```

</details>

## 🔐 Daten & Datenschutz

| Was | Wo |
|---|---|
| 🗄️ Index (Texte & Embeddings) | `~/Library/Application Support/MacCortex/index.sqlite` |
| 💼 Mappen und Mediensammlungen (Auswahl, Beschreibungen, Zusammenfassungen, Einträge der Notfallmappe, Playlists) | `~/Library/Application Support/MacCortex/collections.sqlite` – bleibt beim Zurücksetzen des Index erhalten |
| 💬 Chat-Verlauf (Fragen, Antworten, zitierte Stellen) | `~/Library/Application Support/MacCortex/chats.sqlite` – bleibt beim Zurücksetzen des Index erhalten |
| 📄 Übersichts-PDF zum Ansehen | temporärer Ordner von macOS (`MacCortex-Übersicht`), wird beim nächsten Start entfernt |
| 📦 Laufender Export | temporärer Ordner von macOS (`MacCortex-Export`) mit unverschlüsselten Kopien – wird gelöscht, sobald der Export fertig ist oder abgebrochen wird |
| 🎬 Cover der Mediatheken (verkleinert) | `~/Library/Application Support/MacCortex/MediaArtwork` |
| ⚙️ Einstellungen | macOS-Benutzereinstellungen (`com.netlusche.MacCortex`) |
| 🤖 Modelle | verwaltet von Ollama (`~/.ollama`) |

- Keine Netzwerkzugriffe außer auf dein lokales Ollama (`localhost:11434`) – und auf Netzlaufwerke deiner Mediatheken über die Freigaben von macOS; **Verbinden** bindet sie nur auf deinen Klick ein.
- **Nur wenn du Filmangaben von TMDb einschaltest:** Für jeden Film gehen Titel und Jahr aus dem Dateinamen an `api.themoviedb.org`, Poster kommen von `image.tmdb.org`. Pfade, Dateinamen und Dokumente verlassen deinen Mac nie. Der Schlüssel liegt im Schlüsselbund. Dieses Produkt nutzt die TMDB-API, ist aber nicht von TMDB unterstützt oder zertifiziert.
- Die Texterkennung (Scans, Bilder, Folien aus Bildern) läuft mit Apple Vision vollständig auf deinem Mac.
- MacCortex **liest** deine Dateien nur – es ändert, verschiebt oder löscht sie nie.
- Die App läuft **ohne App-Sandbox**, damit sie deine Ordner direkt lesen kann; macOS fragt trotzdem nach, bevor es Zugriff auf geschützte Orte gewährt.
- 🔒 Mappen- und Chat-Datenbank sind nicht eigens verschlüsselt. Weil eine Notfallmappe Vertragsnummern und Kontakte enthält, schalte **FileVault** ein (*Systemeinstellungen → Datenschutz & Sicherheit → FileVault*) – dann ist sie zusammen mit deinem ganzen Mac geschützt.

## 🧹 Deinstallieren

<details>
<summary>MacCortex vollständig entfernen</summary>

1. **Einstellungen → Allgemein → Beim Anmelden starten** ausschalten und MacCortex beenden.
2. App löschen (aus dem DMG installiert liegt sie in `/Applications`, selbst gebaut in `~/Applications`):
   ```bash
   rm -rf ~/Applications/MacCortex.app /Applications/MacCortex.app
   ```
3. Index, Mappen und Chat-Verlauf löschen:
   ```bash
   rm -rf ~/Library/Application\ Support/MacCortex
   ```
4. Einstellungen löschen:
   ```bash
   defaults delete com.netlusche.MacCortex
   ```
5. Lokale Signatur-Identität entfernen:
   ```bash
   security delete-identity -c "MacCortex Local Signing"
   ```
6. Optional – erteilte Ordnerzugriffe zurücksetzen:
   ```bash
   tccutil reset All com.netlusche.MacCortex
   ```
7. Optional – Embedding-Modell entfernen:
   ```bash
   ollama rm bge-m3
   ```

</details>

## 🩺 Fehlerbehebung

<details>
<summary><b>„Ollama nicht erreichbar“</b></summary>

Ollama starten (`open -a Ollama`) oder in der Übersicht auf **Ollama starten** klicken. Mit aktiviertem *Autostart* (Einstellungen → Ollama) startet MacCortex Ollama, sobald du suchst, chattest oder synchronisierst. Die Adresse in den Einstellungen prüfen (Standard `http://localhost:11434`).
</details>

<details>
<summary><b>Der Hotkey reagiert nicht</b></summary>

Eine andere App nutzt eventuell dasselbe Kürzel – die **Gemini**-App etwa <kbd>⌥</kbd> <kbd>Leertaste</kbd>, macOS selbst <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>Leertaste</kbd> für das Finder-Suchfenster. Unter **Einstellungen → Allgemein** ein anderes Kürzel wählen. Außerdem prüfen, ob MacCortex läuft (Menüleisten-Symbol).
</details>

<details>
<summary><b>macOS fragt nach Updates immer wieder nach Ordnerzugriff</b></summary>

Die App ist vermutlich nur ad hoc signiert. Einmalig `scripts/create-signing-identity.sh` ausführen und mit `scripts/build-app.sh --install --open` neu installieren. Danach erkennt macOS MacCortex über Updates hinweg als dieselbe App.
</details>

<details>
<summary><b>macOS fragt beim Start nach dem Kennwort für den Schlüsselbund</b></summary>

MacCortex liest beim Start den TMDb-Schlüssel aus dem Schlüsselbund. Ist die App mit der lokalen Identität oder ad hoc signiert, hält der Schlüsselbund jeden Neubau für eine neue App und fragt einmal nach deinem Anmeldekennwort – **Immer erlauben** gilt dann bis zum nächsten Neubau. Dauerhaft hilft ein Apple-Development-Zertifikat (siehe [Installation](#-installation)): Dann erkennt der Schlüsselbund MacCortex an der Team-ID wieder.
</details>

<details>
<summary><b>Ein Bild wird nicht (mit seinem Text) gefunden</b></summary>

Prüfe *Einstellungen → Indexierung → Text in Bildern erkennen*. Bilder, die nur in der Cloud liegen, liest MacCortex erst, wenn sie heruntergeladen sind; bis dahin findest du sie über ihren Namen. Auch Fotos ohne erkennbaren Text sind nur über den Namen auffindbar. Handschrift und sehr kleine Schrift erkennt Vision oft nicht zuverlässig.
</details>

<details>
<summary><b>Dateien erscheinen als „Nur in der Cloud“</b></summary>

Das sind nicht heruntergeladene Platzhalter aus iCloud Drive, Google Drive oder OneDrive. MacCortex löst bewusst keine Downloads aus. Die Dateien im Finder herunterladen (oder *Mac-Speicher optimieren* ausschalten) und erneut synchronisieren. Über ihren Namen findest du sie auch so – in der Suche und im Chat.
</details>

<details>
<summary><b>PDFs erscheinen als „Kein Text“</b></summary>

Seit v0.2 werden gescannte Seiten automatisch per OCR erkannt. Was hier noch steht, enthält keinen erkennbaren Text (z. B. Fotos, leere Seiten) oder hat mehr als 150 gescannte Seiten – erkannt werden dann die ersten 150.
</details>

<details>
<summary><b>„Index passt nicht zum Embedding-Modell“</b></summary>

Der Index wurde mit einem anderen Embedding-Modell erstellt. Vektoren verschiedener Modelle sind nicht vergleichbar – in der Übersicht **Neu aufbauen** wählen (oder zum vorherigen Modell zurückwechseln).
</details>

## 🛠️ Entwicklung

```bash
swift test
```

```bash
MACCORTEX_INTEGRATION=1 swift test --filter Integration
```

```bash
MACCORTEX_REPORT_FOLDER=~/pfad/zum/testordner swift test --filter ExtractionReport
```

| Befehl / Variable | Zweck |
|---|---|
| `swift test` | Unit-Tests (ohne Ollama) |
| `MACCORTEX_INTEGRATION=1` | Tests gegen dein lokales Ollama |
| `MACCORTEX_REPORT_FOLDER=…` | Extraktions-Report → `build/extraction-report.md`, dazu Ende-zu-Ende-Tests für Indexierung, Suchqualität und Chat |
| `MACCORTEX_CHAT_MODEL=…` | Chat-Modell für den Integrationstest (Standard `gemma4-64k`) |
| `scripts/build-app.sh [debug] [--install] [--open]` | App bauen (ohne `--install` bleibt sie in `build/`) |
| `MACCORTEX_SIGN_IDENTITY=…` | Mit anderer Identität signieren (z. B. Developer ID) |
| `scripts/make-dmg.sh` | App bauen und als `build/MacCortex-<Version>.dmg` verpacken |
| `swift scripts/make-icon.swift` | App-Icon neu zeichnen und `Resources/AppIcon.icns` schreiben (nur nötig, wenn sich das Icon ändert) |

## 🗺️ Roadmap

**v0.1 – MVP** ✅
- [x] Ollama-Anbindung mit Start bei Bedarf
- [x] Multi-Format-Indexierung mit inkrementellem Sync
- [x] Semantische Suche mit Finder-Anbindung
- [x] RAG-Chat mit Quellenangaben
- [x] Globaler Hotkey, Menüleiste, Start bei Anmeldung

**v0.2 – v0.6** ✅
- [x] 🔀 Hybride Suche (semantisch + Stichwörter, SQLite FTS5)
- [x] 🔄 Versionierte Extraktion – automatische Neuverarbeitung nach Verbesserungen
- [x] 👁️ OCR für eingescannte PDFs (Vision)
- [x] 🎯 Vorschau in der App mit Sprung zur Fundstelle
- [x] 💼 **Mappen** – passende Dokumente sammeln, prüfen und mit Übersichtsdatei exportieren; Mappen bleiben gespeichert und lassen sich später aktualisieren
  - [x] 📁 Themenmappen – zu einem frei gewählten Thema (z. B. „Agiles Projektmanagement“), Übersicht mit Dokumentliste und Zusammenfassung mit Quellenverweisen; Export verschlüsselt oder unverschlüsselt
  - [x] 🆘 Notfallmappe – wichtige persönliche Dokumente nach Kategorien und Unterkategorien, Übersicht mit Vertragsdaten und Kontakten; Export verschlüsselt (Disk Image oder ZIP) mit Ordnern je Kategorie
  - [x] 📁 Suchbereich – Mappen und einzelne Kategorien nur in bestimmten Ordnern durchsuchen
- [x] 🗂️ Dauerhafter Chat-Verlauf – durchsuchbar, Chats anpinnen, mehrere auf einmal löschen
- [x] 🌍 Englische Oberfläche – folgt der Systemsprache, umstellbar in den Einstellungen
- [x] 🎨 App-Icon
- [x] 🔠 Bessere Lesbarkeit – Schriftgrößen in Dialogen und Hinweisen prüfen, kleine Texte eine Stufe größer

**v0.7 – v0.10** ✅

_Index immer aktuell_
- [x] 🔄 Automatischer Abgleich – Änderungen in den eingelesenen Ordnern werden im laufenden Betrieb erkannt; nur geänderte Dateien werden neu eingelesen
- [x] 📦 Verschieben und Umbenennen ohne Neuberechnung – vorhandene Ergebnisse werden anhand des Inhalts wiederverwendet

_Vorschau_
- [x] 🔎 Große Vorschau – Knopf „Vergrößern“ bzw. Doppelklick auf den Kopf der Vorschau öffnet eine große Ansicht über der App, mit markierter Fundstelle und den Knöpfen Öffnen, Im Finder zeigen und Zu einer Mappe hinzufügen; <kbd>Esc</kbd> schließt sie

_Chat versteht Ordner und Mappen_
- [x] 📂 Ordnerfragen im Chat – z. B. „Welche Ordner brauche ich für eine Notfallmappe?“; der Chat bekommt eine Übersicht passender Ordner mit Trefferzahl und Beispieldateien und nennt nur Ordner, die es wirklich gibt; Quellen zeigen ihren Ordnerpfad
- [x] 💼 Chat auf eine Mappe oder bestimmte Ordner beschränken
- [x] ➕ „Zu einer Mappe hinzufügen“ – per Rechtsklick auf Dokumente in Suche und Chat; bei Notfallmappen mit Wahl von Kategorie und Unterkategorie (auch neu anlegen)
- [x] 💬 Bessere Folgefragen im Chat – neues Thema erkennen, Quellen der vorigen Antwort wiederverwenden
- [x] 📤 Chat als Markdown oder PDF exportieren

_Suche_
- [x] 🔍 Filter nach Dateityp, Ordner und Zeitraum
- [x] 🧲 „Ähnliche Dokumente“ – per Rechtsklick auf einen Treffer

**v0.11** ✅

_Mediatheken_ 🎬
- [x] Musik und Filme aus lokalen Ordnern und Netzlaufwerken – ein Eintrag je Album bzw. Film mit allen Fundorten, offline durchsuchbar, Verbinden, Sprachen der Tonspuren, Filter „Filme“/„Musik“, Titel-Treffer, Vorschau mit Cover und Titelliste, Abspielen in VLC
- [x] TMDb-Anreicherung für Filme (Genres, Inhalt, Poster, Originalsprache, Regie, Darsteller, deutsche und englische Titel als ein Eintrag) – optional

_Musik im Chat_ 🎧
- [x] Musik-Vorschläge aus der eigenen Sammlung – nach Genre, Künstler, Jahrzehnt, Samplern, Best-ofs und Singles („New Wave hören“, „die besten Heavy-Metal-Alben“, „Welche Singles habe ich?“)
- [x] Song-Empfehlungen – einzelne Titel aus den Titellisten, direkt aus der Antwort abspielbar und in der Vorschau markiert
- [x] Antworten in der Sprache der Frage, Cover sofort, „alle auflisten“ als Folgefrage

_Mediensammlungen_ 🎵
- [x] Musik-Playlists und Filmsammlungen – per Rechtsklick oder „Als Playlist speichern“ im Chat, frei ordnen, in VLC abspielen
- [x] Export als M3U8, CSV und PDF

**v0.12** ✅

_Filme im Chat_ 🎬
- [x] Film-Vorschläge aus deiner eigenen Sammlung – nach Genre, Regie, Besetzung, Jahrzehnt, Bewertung und Stimmung, auf Deutsch und Englisch; „… schauen“-Fragen auch ohne das Wort „Film“
- [x] Poster und ▶︎ unter der Antwort, „Als Filmsammlung speichern“, „Stattdessen in deinen Filmen suchen“ bei Fragen, die auch Bücher meinen könnten

_Medien überall_ 📀
- [x] Alben und Filme unter den Quellen jeder Antwort mit Cover bzw. Poster und ▶︎
- [x] Chat-Export mit Titeln und Covern bzw. Postern statt Pfaden
- [x] TMDb findet mehr Filme (Titel mit Umlauten, Zusätze im Dateinamen); *Filme prüfen* zeigt auch Filme ohne Treffer
- [x] Neue Screenshots und Demo-Video (16:9)

**v0.13** ✅

_Alles finden_ 🔎
- [x] Suche über Dateinamen – auch für Bilder, Archive, E-Books und Dateien nur in der Cloud; klare Namenstreffer ganz oben
- [x] Tippfehler bei Dateinamen werden toleriert („Sheat“ → „Sheet“), richtig geschriebene Wörter bleiben genau
- [x] 🖼️ OCR für Bilddateien (JPEG, PNG, HEIC, TIFF, WebP …) und für Folien, die nur aus Bildern bestehen – abschaltbar
- [x] Identische Kopien als ein Eintrag mit weiteren Orten – die lokale Kopie vorne (Suche, Chat, Ähnliche Dokumente, Mappen)
- [x] Chat findet Dateien ohne gelesenen Inhalt über ihren Namen und nennt auf Nachfrage alle Orte einer Datei

_Unter der Haube_
- [x] Signierung mit Apple-Development-Zertifikat – keine Schlüsselbund-Abfrage nach jedem Neubau

_Kleinere Verbesserungen_
- [x] Handlung und Genres von TMDb in der Sprache der App (bisher immer deutsch)
- [x] Hinweis, dass ein Sprachwechsel die Steckbriefe der Mediatheken neu schreibt
- [x] Kopfzeile der Alben-, Film- und Songlisten im Chat bricht in schmalen Spalten nicht mehr um

**Mediatheken – als Nächstes** 🎬
- [ ] Lokales Modell ergänzt fehlende und feinere Musik-Genres und Stimmungen („ruhig“) sowie Filme ohne TMDb-Treffer
- [ ] Gesamtübersicht als PDF und CSV
- [ ] Apple-Musik-Mediathek als Quelle (Wiedergaben, Bewertungen)

**Später**
- [ ] 📚 E-Book-Bibliothek (EPUB, auch PDF) als eigene Mediathek – Bücher, die zwischen den übrigen Dokumenten liegen, zählen weiter mit (eigener Plan)
- [ ] 🎧 Hörbücher als eigene Mediathek
- [ ] 🔎 Lücken in der Musiksammlung finden („Welche Alben von Depeche Mode fehlen mir?“) – Abgleich mit einer Diskografie aus externer Quelle (z. B. MusicBrainz)
- [ ] 🗂️ Ordnerfragen ohne Thema („Welche Ordner gibt es?“) – Übersicht der oberen Ordnerebenen mit Dateizahl
- [ ] 🗃️ Archiv- und Ablageordner bei Ordnerfragen nachrangig behandeln – nur, falls sie im Alltag stören
- [ ] 📌 Chat-Verlauf: angepinnte Chats deutlicher vom übrigen Verlauf absetzen
- [ ] 🧮 Geringerer Speicherbedarf des Suchindex (platzsparenderes Zahlenformat) – erst, wenn er spürbar wird
- [ ] 📧 Google Workspace (Mail & Kalender über OAuth 2)
- [ ] ✅ Apple Erinnerungen (EventKit) & 🗒️ Apple Notizen
- [ ] 🛠️ Chat mit Werkzeugen (Tool Calling) – das Modell durchsucht Ordner und Index selbst. ⚠️ Risiko: Mit lokalen Modellen deutlich langsamer und weniger verlässlich (falsche oder erfundene Werkzeugaufrufe, lange Antwortzeiten) und ein größerer Umbau des Chats – nur, falls die Ordnerfragen nicht ausreichen

## 📦 Veröffentlichung (für Maintainer)

Für die Weitergabe über den eigenen Mac hinaus (z. B. als `.dmg`-Download) muss MacCortex mit einer **Developer ID** signiert und von Apple **notarisiert** werden (Apple Developer Program). Der Betrieb ohne App-Sandbox ist außerhalb des Mac App Store erlaubt. Das Build-Skript akzeptiert bereits eine andere Identität über `MACCORTEX_SIGN_IDENTITY` (ohne diese Angabe nimmt es ein vorhandenes Apple-Development-Zertifikat, sonst die lokale Identität); `scripts/make-dmg.sh` erzeugt das Disk Image. Hardened Runtime und Notarisierung folgen noch.

**Übersetzungen:** Die Texte im Code sind englisch und dienen als Schlüssel des String Catalogs `Resources/Localizable.xcstrings`; Deutsch ist die Übersetzung (`Resources/de.lproj/InfoPlist.strings` für die Zugriffstexte). `scripts/build-app.sh` kompiliert den Katalog in die App. Nach neuen oder geänderten Texten `scripts/l10n.py sync` ausführen (baut, übernimmt neue Texte in den Katalog und nennt fehlende Übersetzungen), die deutschen Werte ergänzen (in Xcode oder mit `scripts/l10n.py set`) und mit `scripts/l10n.py check` prüfen; auch `swift test` prüft den Katalog.

## 📜 Lizenz

MacCortex steht unter der [MIT-Lizenz](LICENSE).

<div align="center">
<sub>Gebaut mit Swift, SwiftUI und ❤️ für Local-First-Software.</sub>
</div>
