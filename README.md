<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="MacCortex app icon">

# MacCortex

**Your private, fully local second brain for macOS.**<br>
Index your documents, search them by meaning and chat with them — without a single byte leaving your Mac.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#-requirements)
[![Apple Silicon](https://img.shields.io/badge/Apple-Silicon-555555?logo=apple&logoColor=white)](#-requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://www.swift.org)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?logo=swift&logoColor=white)](https://developer.apple.com/xcode/swiftui/)
[![Ollama](https://img.shields.io/badge/LLM-Ollama-111111?logo=ollama&logoColor=white)](https://ollama.com)
[![100% local](https://img.shields.io/badge/privacy-100%25%20local-2EA44F?logo=lock&logoColor=white)](#-data--privacy)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[Features](#-features) · [Installation](#-installation) · [Usage](#-usage) · [How it works](#%EF%B8%8F-how-it-works) · [Troubleshooting](#-troubleshooting) · [Roadmap](#%EF%B8%8F-roadmap)

🇩🇪 [Deutsche Version](README.de.md)

</div>

---

> [!NOTE]
> MacCortex is in early development (**v0.13.0**). The user interface is available in **English** and **German** — it follows your system language and can be switched under **Settings → General → Language**.

https://github.com/user-attachments/assets/33ec591c-f380-47fa-8b95-6e99341594ba

<table>
  <tr>
    <td width="50%"><img src="docs/images/search-en.png" alt="Search with preview and highlighted passage"><br><sub>🔎 <b>Search</b> – by meaning, with a preview that jumps to the passage</sub></td>
    <td width="50%"><img src="docs/images/chat-en.png" alt="Chat answer with clickable sources"><br><sub>💬 <b>Chat</b> – answers from your documents with clickable sources</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/collection-en.png" alt="Collection overview with summary"><br><sub>💼 <b>Collections</b> – summary and descriptions by your local model</sub></td>
    <td width="50%"><img src="docs/images/emergency-en.png" alt="Emergency folder checklist"><br><sub>🆘 <b>Emergency folder</b> – important papers by category</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/music-en.png" alt="Chat answer with recommended songs, covers and the album preview"><br><sub>🎵 <b>Music in the chat</b> – songs and albums from your own collection, ready to play</sub></td>
    <td width="50%"><img src="docs/images/films-en.png" alt="Chat answer with recommended films, posters and film details"><br><sub>🎬 <b>Films in the chat</b> – suggestions from your film library with posters and details</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/media-collections-en.png" alt="Playlist with songs and album preview"><br><sub>📀 <b>Media collections</b> – playlists and film collections, exportable</sub></td>
    <td width="50%"><img src="docs/images/media-search-en.png" alt="Search results with albums and a film"><br><sub>🔎 <b>Media libraries</b> – albums and films in the search, with track list and preview</sub></td>
  </tr>
</table>

<sub>Document screenshots show sample documents – all names and numbers are fictional. Media screenshots show a real music and film collection.</sub>

## 📑 Contents

- [✨ Features](#-features)
- [📋 Requirements](#-requirements)
- [🚀 Installation](#-installation)
- [🧭 Usage](#-usage) — [Overview](#overview) · [Keyboard shortcuts](#keyboard-shortcuts) · [File names and copies](#file-names-and-copies) · [Preview](#preview) · [Media libraries](#media-libraries) · [Chat](#chat) · [Collections](#collections) · [Emergency folder](#emergency-folder) · [Media collections](#media-collections) · [Menu bar & launch at login](#menu-bar--launch-at-login)
- [📄 Supported formats](#-supported-formats)
- [⚙️ How it works](#%EF%B8%8F-how-it-works)
- [🔐 Data & privacy](#-data--privacy)
- [🧹 Uninstall](#-uninstall)
- [🩺 Troubleshooting](#-troubleshooting)
- [🛠️ Development](#%EF%B8%8F-development)
- [🗺️ Roadmap](#%EF%B8%8F-roadmap)
- [📦 Distribution (maintainers)](#-distribution-maintainers)
- [📜 License](#-license)

## ✨ Features

| Feature | What you get |
|---|---|
| 🔒 **100 % local** | Embeddings and answers come from your own [Ollama](https://ollama.com) instance. No cloud, no account, no tracking. |
| 📚 **13 file formats and images** | Text, Markdown, PDF, Word (incl. legacy `.doc`), RTF, PowerPoint, Excel, Pages, Keynote, Numbers, OpenDocument — read with **built-in macOS technologies**, no third-party parsers. Text in **images** and in picture-only slides is recognised on your Mac by Apple Vision. All other files (e.g. ZIP, EPUB, Google shortcuts) can be found by their **name**. |
| 🧩 **Structure-aware chunking** | Paragraphs and sentences for prose, one chunk per slide (incl. speaker notes), row blocks with a repeated header for spreadsheets. |
| ⚡ **Incremental & automatic sync** | Modification date, size and SHA-256 hash — only changed content is re-embedded. New and changed files are picked up while the app runs and synced about 30 seconds after the last change. Moved, renamed and copied files are recognised by their content and taken over without re-reading; collections and chat sources follow the new location. Cloud placeholders are skipped, never downloaded. |
| 🔍 **Hybrid search** | Find documents by meaning **and** by exact terms (names, numbers, abbreviations) — even across languages. Relevance score, location (“Page 4”, “Slide 2”), highlighted excerpt, a *verbatim* badge, the file’s modification date and **Show in Finder**. Filters for file type, folder and time range; **similar documents** by right-click. **File names** count too (even with typos), **identical copies** appear as one entry — the local copy first. |
| 🎯 **Preview that jumps to the passage** | Sidebar in search and chat: PDFs jump to the page and highlight the search terms; text, Markdown, Word, RTF and ODT files scroll to the highlighted passage. PowerPoint, spreadsheets and iWork via Quick Look with the location shown above. |
| 🎬 **Media libraries** | Make music and films searchable — from local folders or network drives (even while they are not connected). One entry per album or film with all its locations, cover, track list and audio languages; play in VLC. |
| 🎵 **Media collections** | Music playlists and film collections from your libraries — add songs, albums or films by right-click (or save a chat answer as a playlist), arrange them freely, play them in VLC in one go, **export** as M3U8, CSV or PDF. |
| 💬 **Chat with your documents** | Retrieval-augmented answers with **clickable citations** `[1]` — and an honest “nothing found” instead of made-up answers. Also finds files whose content isn’t read by their name, and names every location of a file when asked. Chats are saved, searchable and can be pinned. |
| 💼 **Collections** | Enter a topic — MacCortex suggests matching documents, you decide what goes in. Collections are saved, can be refreshed later and can be limited to specific folders. An overview with short descriptions and a summary with source references, written by your local model and editable. **Export** as an encrypted disk image or ZIP (AES-256) or unencrypted, including the overview as PDF, HTML and Markdown. |
| 🆘 **Emergency folder** | Gather important personal documents by category and subcategory — with a checklist, a search scope per category and an emergency overview with provider, numbers and contacts that your local model takes from the documents (only what is literally there) and you review. **Export** encrypted, with a folder per category. |
| ⌨️ **Global hotkey & menu bar** | Bring up the search from any app (default <kbd>⌥</kbd> <kbd>Space</kbd>), menu bar icon, optional launch at login without a window. |
| 🤖 **Model choice** | Any locally installed Ollama chat model, picked from a dropdown. MacCortex starts Ollama on demand. |

## 📋 Requirements

| | Minimum | Recommended |
|---|---|---|
| 💻 Mac | Apple Silicon (M1 or newer) | M2 Pro/Max or newer |
| 🍎 macOS | 14 Sonoma | latest |
| 🧠 Memory | 16 GB (with a small chat model, ~8B) | 32 GB+ for 26B–27B chat models |
| 💾 Disk | ~2 GB (embedding model + app) | ~20 GB+ for a large chat model, plus ~4 KB per indexed chunk |
| 🛠️ Tools | Xcode Command Line Tools (Swift 6) | Xcode |

## 🚀 Installation

> [!TIP]
> Every step happens in **Terminal**. Commands can be copied one by one.

### 1 · Developer tools

```bash
xcode-select --install
```

> Only needed if you build MacCortex yourself (step 5, option B). Already have Xcode? Then you can skip this step. Check with `swift --version` (Swift 6 or newer).

### 2 · Homebrew

If you don't have [Homebrew](https://brew.sh) yet:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

### 3 · Ollama

Install the Ollama app and start it once:

```bash
brew install --cask ollama-app
```

```bash
open -a Ollama
```

> Alternatively download it from [ollama.com/download](https://ollama.com/download). MacCortex talks to Ollama at `http://localhost:11434` and starts the Ollama app by itself when needed.

### 4 · Models

The **embedding model** (required — multilingual, very good with German and English):

```bash
ollama pull bge-m3
```

A **chat model** of your choice, for example:

```bash
ollama pull gemma4:26b
```

> 💡 Large models give better answers but need more memory. With 16 GB of RAM pick a smaller model from the [Ollama library](https://ollama.com/library).

### 5 · Install MacCortex

**Option A – Download (DMG):** download `MacCortex-<version>.dmg` from the [Releases](https://github.com/netlusche/MacCortex/releases) page, open it and drag **MacCortex** onto **Applications**.

> [!IMPORTANT]
> MacCortex is not yet signed with an Apple Developer ID, so macOS blocks the first launch. Open MacCortex once, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the MacCortex message, and confirm. After that it opens normally.

**Option B – Build from source:**

```bash
git clone https://github.com/netlusche/MacCortex.git
```

```bash
cd MacCortex
```

Set up a signing identity once — so macOS recognises MacCortex as the same app across updates (folder permissions, login item, keychain). **Recommended:** a free **Apple Development certificate** — sign in with your Apple ID in Xcode under *Settings → Accounts* and add *Apple Development* with “+” under *Manage Certificates …* for your team. The build script picks it up automatically. If your Mac lacks the intermediate certificate “Apple Worldwide Developer Relations – G3” (from [apple.com/certificateauthority](https://www.apple.com/certificateauthority/)), add it to the login keychain:

```bash
security import ~/Downloads/AppleWWDRCAG3.cer -k ~/Library/Keychains/login.keychain-db
```

Without an Apple ID a local identity works too — macOS then asks once for the keychain after every rebuild (see [Troubleshooting](#-troubleshooting)):

```bash
scripts/create-signing-identity.sh
```

Build, install and launch — replaces an existing app in `/Applications` (e.g. from the DMG), otherwise installs to `~/Applications`:

```bash
scripts/build-app.sh --install --open
```

### 6 · First start

1. 📁 **Overview → Folders → Add Folder …** — start with a small test folder.
2. ✅ Confirm the macOS permission prompt for *Documents* / *iCloud Drive* if it appears.
3. ⏳ Indexing starts automatically; progress is shown on the dashboard.
4. ⌨️ Choose your hotkey under **Settings → General**.
5. 🌍 Optional: pick the language under **Settings → General → Language** (*System Language*, *English* or *Deutsch*) — it takes effect after a restart, which the settings offer right away.

## 🧭 Usage

### Overview

| Card | What it shows |
|---|---|
| 🖥️ **Ollama** | Connection status, version, embedding model, installed models |
| 📚 **Knowledge index** | Files, chunks, last sync, database size, automatic sync status, progress with pause/cancel (with remaining time for large syncs), reset index; below, the number of other files that are found by their name only |
| 📁 **Folders** | Switch folders on/off, add or remove them (switched-off folders are removed from the index) |
| ⚠️ **Notices** | Files with errors, without text (e.g. scans), cloud-only or too large |

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| <kbd>⌥</kbd> <kbd>Space</kbd> *(configurable)* | Show search from any app / hide MacCortex |
| <kbd>↓</kbd> <kbd>↑</kbd> | Move from the search field into the results / between results |
| <kbd>Space</kbd> | Show/hide the preview of the selected result |
| <kbd>⌘</kbd> <kbd>Y</kbd> | Large preview (Search, Chat, Collections); inside, <kbd>←</kbd> <kbd>→</kbd> step through, <kbd>esc</kbd> or <kbd>Space</kbd> closes |
| <kbd>↩</kbd> or double-click | Open the document |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Show the document in Finder |
| <kbd>esc</kbd> | Clear the search |
| <kbd>↩</kbd> / <kbd>⇧</kbd> <kbd>↩</kbd> | Chat: send / new line |
| <kbd>⌫</kbd> | Chat history: delete the selected chats (asks first) |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings |

### Search filters

- Below the search field are three quiet chips: **All Types**, **All Folders** and **Any Time**. A chosen filter turns the chip blue; ✕ removes it again. Filters apply to every further search while MacCortex is running.
- **File type:** PDF, text documents (Word, Pages, OpenDocument, RTF), notes & text (Markdown, text), presentations (PowerPoint, Keynote), spreadsheets (Excel, Numbers, OpenDocument), **images** (JPEG, PNG, HEIC …) as well as **Films** and **Music** from your media libraries — only types that are in your index.
- **Folder:** one of your indexed folders, a recently used folder (shared with the chat) or *Choose Folders …*. A parent folder that contains indexed folders works too (e.g. your home folder); folders outside the index are not taken and a note says so. Right-click a result → **Search Only in This Folder**. With several folders chosen, the menu lists them: each can be removed from the selection or made the only one. At the bottom, *Choose Folders …* becomes **Add Folders …** once folders are chosen and extends the selection. Your **media libraries** and folders inside them can be chosen too; an album or film matches if any of its versions lies in the folder (e.g. `Music/Depeche Mode` as an artist filter).
- **Time range:** last 7 days, 30 days, 12 months, this year, last year or a *Custom Range …* — by the date the file was last **modified** (copying or moving files can change it), not a date inside the document. For albums and films it is when they came into your collection (date of the oldest version) — not the release year; search finds that (e.g. “1983”).
- If nothing matches, **Remove Filters** brings back all results. Preview and large preview show the filtered results.

### File names and copies

- **File names:** search also compares your words with file names — case and umlauts don’t matter, short parts like “II” count. A matching name earns extra points; at most two files move right to the top, and only for a clear file-name search: at least two words, all in the name, covering most of it (badge *file name*). For “invoice” the content still decides.
- **Typos:** if a word appears in no file name, small typos are tolerated (“Sheat” → “Sheet”, “Kanbn” → “Kanban”) — one from 5 letters, two from 9. Correctly spelled words stay exact: “Vertrag” (contract) doesn’t find “Vortrag” (talk).
- **Files whose content isn’t read** — images without text, files only in the cloud or above the size limit, archives, e-books, HTML, Google shortcuts — are found by their name. The row says *Only the file name is searched*; the preview shows the file with Quick Look without downloading cloud-only files. Technical files (fonts, databases, caches) are left out.
- **Identical copies** (the same content in several places) appear as **one** entry with *Also in N other locations* to expand; a click reveals the copy in Finder. The **local** copy always comes first — before iCloud Drive and cloud providers (Google Drive, OneDrive …), which come before drives under `/Volumes`; among several local copies the one with the shorter path. This applies to *Similar Documents*, chat sources and new suggestions in collections as well.

### Similar documents

- Right-click a search result, a chat source or a document in a collection → **Similar Documents** — or use the same button at the top of the preview. Search then lists documents close in content — other versions, the same kind of document from other years, related material — and the search field shows “Similar to …” as a chip. The document you started from stays on top, marked *Source Document* and shown in the preview.
- Works without Ollama, from the stored vectors only (about 0.2–0.3 s). Identical copies of the document are left out, identical contents appear once — with their other locations. Filters apply here too.
- ✕ on the chip or <kbd>esc</kbd> returns to the previous search with its results and selection; typing starts a new search.

### Media libraries

- **Overview → Media Libraries → Add Media Library …**: choose a folder, then name, contents (music or films) and — for films — the language if the folder is uniform: **original version**, German or English. Expected layout: music `Artist/Album/Tracks`, films `Title (Year).mp4` or one folder per film.
- MacCortex **only reads** — per album the file list and the tags of one track, for films the running time, resolution and the languages of audio tracks and subtitles (mp4/m4v — many files don’t state the language of their audio track, though; then the library language applies, otherwise “unknown”). Changed albums are detected by the date of their folder; nothing is hashed or read in full — important for slow network drives.
- **One entry per album or film** — even if it lies in several libraries (e.g. `Music` and `Music_Lossless`, English and German versions). The result row shows the preferred location and “also in: …”, the preview all versions with format, languages and size. For music the lossless version comes first, for films the one chosen in **Settings → Media Libraries → Preferred Film Version** (original version, German or English). A language word in the search applies to that search only: “Control German” shows and plays the German version, “Alien original” the original version.
- **Network drives:** if one is not connected, everything stays searchable and nothing is deleted; the library shows *Not Connected* with **Connect** (using the keychain or the macOS sign-in). Libraries are synced when the drive is mounted, at launch (if the last sync is more than 12 hours ago) and with **Sync Now**. While documents are being synced, the media sync waits.
- **Search:** if the search exactly matches a title, artist or track title, the entry comes first (badge *Title*). If it matches a track, the row shows it with ♪ — a click plays exactly that track.
- **Play:** double-click, ▶︎, right-click or the preview — in **VLC** (an album as a playlist, multi-part films with all parts), without VLC in QuickTime Player. In the preview every track and every version can be played on its own.
- 🎞️ **Film details from TMDb** (optional): switch on *Settings → Film Details from TMDb* and enter a free [TMDb key](https://www.themoviedb.org/settings/api) (stored in the keychain). MacCortex then loads genres, plot, poster, running time, rating, original title and **original language**, director and main cast for each film — versions with German and English titles (“Alien”, “Alien – Das unheimliche Wesen …”) become **one** entry, and search finds films by cast or by their title in the other language. Uncertain matches and films TMDb couldn’t find are listed in the card under *Check Films* — confirm the suggestion, search for the right film or keep it without details; a wrong film can be corrected in the preview (*Wrong Film? Choose Another …*). Only title and year are sent to TMDb. You need a free TMDb account for the key. **Without a key**, MacCortex recognises films by their file names — searchable and playable, just without poster, genres and plot; film questions in the chat by genre or people need the TMDb details.
- **Similar Documents** for an album shows only albums, for a film only films.
- Albums and films don’t go into collections — they have their own [media collections](#media-collections).
- 🎧 **Music in the chat:** questions like “Suggest the 3 most recommendable heavy metal albums”, “What do I have by Depeche Mode?”, “Which singles do I have?” or “Which Smiths songs do you recommend?” are answered from your **whole** collection — in the language of your question. The chat gathers matching albums by genre, artist, decade or kind (samplers, best-ofs, singles), and the model picks a few with a short reason — only what you own. Ask for **songs** and it recommends single tracks from the albums’ track lists. Below the answer the albums or songs appear with cover and ▶︎ (the first 8, the rest via *Show All*); a click shows the album in the preview with the song highlighted. **Save as Playlist** puts them into a [media collection](#media-collections). Follow-ups like “Any others?” or “Can you list them all?” keep the wish.
- 🎬 **Films in the chat** (with the TMDb details): questions like “Which sci-fi films do I have?”, “Films by Kubrick”, “Recommend a good war movie” or “I’d like to watch something dark tonight” are answered from your **whole** film library — by genre, director or cast, decade, rating (“the best”, “classic”) or mood (“funny”, “dark”, “cozy”). With *watch* or *film* in the question it’s clear that films are meant; a question like “Which crime stories do I have?” is answered from your documents (they could be books), with **Search Your Films Instead** below. The films appear with poster and ▶︎; **Save as Film Collection** puts them into a [media collection](#media-collections). In other answers, too, albums and films among the sources show cover or poster and ▶︎.

### Preview

- Selecting a search result or clicking a chat source opens the **preview** on the right — without leaving the app.
- **PDF:** jumps to the page of the passage, search terms highlighted in yellow. Pages that are mostly an image or a scan are shown, but terms can’t be highlighted there.
- **Text, Markdown, Word, RTF, ODT:** the document as on paper, scrolled to the passage highlighted in light blue.
- **PowerPoint, Excel, Pages, Keynote, Numbers:** Quick Look from the start of the document — jumping to a slide or row isn’t technically possible there; location and excerpt are shown above.
- **Images:** Quick Look with the recognised text above. Files known by their name only are shown with Quick Look without a passage; for cloud-only files a note appears instead of downloading them.
- In search, clicking one of the “weitere Stellen” (further passages) shows exactly that passage.
- 🔎 **Large preview:** the *Enlarge* button at the top of the preview, a double-click on its header or <kbd>⌘</kbd> <kbd>Y</kbd> — the document appears large on top of the app, text as an easy-to-read paper column. At the top: *Open*, *Reveal in Finder* and (in Search and Chat) *Add to a Collection*; ‹ › or <kbd>←</kbd> <kbd>→</kbd> step through the results, the passages of an answer or the documents of a collection — the selection behind follows. <kbd>esc</kbd>, <kbd>Space</kbd>, ✕ or a click outside closes it.

### Chat

- Answers are based **only** on up to 8 matching passages from your documents.
- Every statement carries a citation like `[1]` — click it to see the passage in the preview sidebar; “Open” and “Show in Finder” are in the source’s context menu.
- Sources are grouped by file, cited passages are highlighted.
- 🖼️ **Files by their name:** if the name of a file whose content isn’t read (an image without text, cloud-only, an e-book, a ZIP …) clearly matches the question, the chat includes it — “Do I have the book Die drei Fragezeichen und der schwarze Skorpion?” finds the e-book that way. The answer names the file and says its content is unknown; the reason is shown below the source.
- 📍 **Copies:** if a source exists in several places, *Also in N other locations* appears below it. Ask where something is (“Where is the PSM II cheat sheet stored?”) and the answer names every location.
- If nothing relevant is found, MacCortex says so **without** calling the language model.
- 💬 **Follow-up questions** (“And 1900?”, “Summarize that”, “When did I hand it in?”) keep the context of the previous question: the search includes the previous question, and the sources cited in the previous answer come first — the sources box then says “with reference to the previous question”. If a question brings up a new topic (“Where is the Sparrenburg?” after a question about Scrum), MacCortex searches for that alone. This is decided without an extra model call: if the new thing doesn’t appear in any document together with the previous topic, it’s a new topic.
- 📤 **Export a chat:** the share button at the top of the chat or a right-click on a chat in the history → *Export as Markdown …* or *Export as PDF …*. The file contains the questions and answers and, for each answer, the cited sources with location and folder — folders as shown in the app, starting at the indexed folder, without full paths. In the PDF, references like [1] jump to the source below. Albums and films appear with their title — in the PDF with cover or poster — instead of a path.
- 📂 **Folder questions:** every source shows the folder it is stored in. Ask where something is or which folders belong to a topic (“Where do I find everything about my taxes?”, “Which folders do I need for an emergency folder?”) and MacCortex adds an overview of matching folders: counted from many search hits and matched by folder name, condensed to the topmost folder that carries the topic, copies in other folders left out. The answer only names these folders, cited as `[O1]`; a click opens the folder in Finder. “Where is the Sparrenburg?” stays an ordinary question about your documents.
- 💼 **Limit the chat to a collection or folders:** the scope chip on the left of the input field shows what the chat searches — *All Documents* by default. Choose a collection, *Choose Folders …* (a parent folder of indexed folders works too) or a recently used scope; ✕ searches everything again. A folder scope can be edited in the same menu: remove single folders, keep only one, or **Add Folders …**. The scope is saved with the chat and applies from the next question on; a quiet line in the conversation marks the change (“From here: only …”). Shortcuts: **Ask in Chat** in a collection opens a new chat limited to its documents, and **Ask Only Here** on a folder in an answer limits the chat to that folder. If nothing matches, the answer says so for the scope (“I can’t find anything about this in …”). A new chat always starts with all documents.

**Chat history** — a column on the left, shown or hidden with **History** in the toolbar:

- 🗂️ Chats are saved automatically as soon as you ask the first question; the title is that question. MacCortex starts with an empty chat.
- 🔎 The search field searches titles, questions and answers (case and umlauts don’t matter).
- 📌 Pinned chats stay on top, the rest are grouped by day (*Today*, *Yesterday*, *Previous 7 Days*, *Older*). Via “⋯” or right-click: pin, rename, delete.
- ⌘-/⇧-click selects several chats to pin or delete them together.
- ⏳ An answer keeps running when you switch chats; a notice takes you back. Only one answer runs at a time.
- Old answers stay readable with their sources — even if the index changes or a file was moved.
- ⚙️ **Settings → Chat History**: turn saving off (existing chats stay) or delete all chats — optionally keeping the pinned ones.

### Collections

A collection gathers the documents on one topic, e.g. “Agile project management”.

- ➕ **Create:** *Collections* → **+** (<kbd>⌘</kbd> <kbd>N</kbd>), enter the topic and optionally a name. MacCortex searches your index by meaning and by keyword and lists suggestions.
- 📁 **Search scope:** when creating or editing, choose *All folders in the index* or *Only specific folders* (including subfolders) — e.g. only “Finance”. Only folders inside your index can be chosen. The collection then shows “Searches only: …”.
- ✅ **Review:** tabs *Suggestions* · *In Collection* · *Excluded*. <kbd>↩</kbd> adds, <kbd>⌫</kbd> excludes, <kbd>Space</kbd> shows the preview; multiple selection works. Identical copies are listed once; whole folders can be hidden from the suggestions via the context menu.
- ➕ **Add from Search and Chat:** right-click a search result or a source in the chat → *Add to a Collection* → choose a collection; for an emergency folder also the category and subcategory, or *New Category …* / *New Subcategory …* (the name also serves as a search term on the next refresh). A checkmark shows where the document already is. The same menu sits behind the collection icon at the top of the preview. A notice confirms it, with *Open* and *Undo*; it stays until your next search or question. A suggested or excluded document is added; identical copies are recognised. In the collection it is marked *Added by You* as long as the collection’s own search doesn’t find it; refreshing keeps it.
- 🔄 **Refresh** finds new matching documents and marks them as new — your decisions are kept, even after you change the topic.
- ⋯ **Actions:** the ⋯ button next to each collection (or a right-click) offers refresh, edit and delete. Deleting a collection never touches your files.
- 📝 **Overview** (switch *Documents | Overview*): short descriptions per document and a topic summary with clickable source references `[1]`, written by your local chat model on request. Edit them before you pass a collection on; your own texts are never overwritten. The summary can be left out.
- 📄 **View as PDF**: the overview as an A4 PDF, the way it will be included in the export — open it in Preview to print or save it.
- 📦 **Export …** (in the overview or the ⋯ menu): one file with the overview (`Overview.pdf`, `.html`, `.md`) and a `Documents` folder with copies of the documents — named in the language of the user interface (German: `Übersicht`, `Dokumente`). Documents that no longer exist are left out and listed beforehand.

| Format | Security | The recipient opens it … |
|---|---|---|
| 🔒 Encrypted disk image (`.dmg`) — *recommended* | high (AES-256), file names hidden too | on a Mac by double-click, then the password |
| 🔒 ZIP with AES-256 | high (AES-256), file names visible | with 7-Zip (Windows) or Keka (Mac) |
| ⚠️ ZIP, classic encryption | low (ZipCrypto) — only keeps out casual readers | almost anywhere by double-click, then the password |
| 🔓 ZIP without encryption | none | anywhere by double-click |

MacCortex never stores the password — share it with the recipient through a different channel than the file.

### Emergency folder

An emergency folder gathers what your family needs in an emergency — insurance, contracts, accounts, powers of attorney.

- 🆘 **Create:** *Collections* → **+** → *New Emergency Folder …*. Ten categories are predefined (insurance with subcategories such as liability or home contents & buildings, property & loans, taxes, bank, pension …). With the English user interface the predefined search terms are English **and** German, so German paperwork is found as well. Tick what applies, adjust the search terms, add your own categories and subcategories. Existing emergency folders keep their category names when you switch the language.
- 📁 **Search scope per category:** every category and subcategory searches like the collection by default — or only in specific folders, e.g. “Finance/Insurance/Liability”. Its own scope replaces the inherited one.
- ✅ **Checklist:** the status of every category at a glance, subcategories expandable; *Doesn’t Apply* hides suggestions. Right-click a document to move it to another category — that sticks after refreshing.
- 📝 **Overview:** on request, your local model reads provider, contract and customer number, contact, contribution and notice period from the documents in the collection. Numbers, contact details and amounts are only taken if they appear literally in the document. Automatically filled entries stay *not checked* until you tick them; edited or checked entries are never overwritten. Add your own entries (e.g. your GP) and *Important Notes*.
- 📦 **Export …:** encrypted only (disk image or ZIP). Documents are placed in numbered folders per category (`Documents/01 Insurance/01 Liability/…`); the emergency overview (PDF, HTML, Markdown) links to them, marks unchecked details and lists categories without documents.

> [!IMPORTANT]
> The emergency folder helps you collect documents — it is not legal advice. Automatically filled details can be attributed wrongly (e.g. a broker’s e-mail instead of the insurer’s) — please review them.

### Media collections

Music playlists and film collections from your media libraries — music and films are never mixed.

- 🎵 **Create:** *Media Collections* → **+** → *New Music Playlist …* (<kbd>⌘</kbd> <kbd>N</kbd>) or *New Film Collection …*.
- ➕ **Add:** right-click an album in the search, a track in the preview’s track list or a song or album row in the chat → *Add Song to a Playlist* or *Add Album to a Playlist*; for films *Add to a Film Collection*. The symbol at the top of an album’s or film’s preview offers the same. An album goes in as its songs. A checkmark shows what is already there — click again to take it out; “(3 of 10)” means only some of an album’s songs are in, a click adds the rest. *New Playlist …* in the menu creates one and adds right away.
- 💬 **From the chat:** **Save as Playlist** above the songs or albums of a music answer — the question is suggested as the name.
- ↕️ **Arrange & play:** drag songs into any order, <kbd>⌫</kbd> removes; double-click or ▶︎ plays, **Play All** plays the whole playlist in VLC. A click shows the album or film in the preview, songs highlighted. Entries that are no longer in your media libraries stay listed, greyed out.
- 📤 **Export …** (⋯ menu): **M3U8** (for VLC and other players — the paths point to your media libraries), **CSV** (a table for Excel, Numbers or LibreOffice) or **PDF** with covers or posters, without file paths.

### Menu bar & launch at login

- 🧠 The menu bar icon offers status, search, chat, sync and settings. Closing the window keeps MacCortex running.
- 🔁 **Launch at login** (Settings → General): MacCortex starts silently — **no window and no Ollama start**. It only syncs if Ollama is already running; otherwise the sync is queued and runs once Ollama is up (MacCortex starts Ollama when you actually search or chat).
- 🔄 **Automatic sync** (Settings → Indexing, on by default): while MacCortex is running, changes in the indexed folders are picked up about 30 seconds after the last change (at the latest after 5 minutes of continuous changes). It never starts Ollama on its own — it waits until Ollama is running, and also while Low Power Mode is on. From 200 new or changed files on, Overview and Search show a notice with a rough remaining time, pause and cancel.
- 🧷 The Dock icon can be hidden in the settings.

## 📄 Supported formats

| Format | Extensions | Extracted with | Structure kept |
|---|---|---|---|
| 📝 Text & Markdown | `.txt` `.md` | Foundation (UTF-8 / Windows-1252) | Markdown headings |
| 📕 PDF | `.pdf` | PDFKit · **Vision OCR** for scanned pages | Pages |
| 📘 Word | `.docx` `.doc` | AppKit / TextKit | Paragraphs |
| 📄 Rich Text | `.rtf` | AppKit / TextKit | Paragraphs |
| 📙 OpenDocument Text | `.odt` | AppKit / TextKit | Paragraphs |
| 📊 PowerPoint | `.pptx` | Built-in ZIP + XML reader · **Vision OCR** for picture-only slides | Slides & speaker notes |
| 📈 Excel | `.xlsx` | Built-in ZIP + XML reader | Sheets, rows, header |
| 📈 OpenDocument Spreadsheet | `.ods` | Built-in ZIP + XML reader | Sheets, rows, header |
| 🍏 Pages · Keynote · Numbers | `.pages` `.key` `.numbers` | Spotlight importers (`mdimport`) | Plain text |
| 🖼️ Images | `.jpg` `.jpeg` `.png` `.heic` `.heif` `.tif` `.tiff` `.webp` `.gif` `.bmp` | **Vision OCR** (can be switched off) | Recognised text |

All other files in your folders can be found by their **name** — except technical files such as fonts, databases and caches.

> [!IMPORTANT]
> **Known limitations:** scanned pages are recognised on-device with Apple Vision (German & English preferred, up to 150 OCR pages per PDF) — handwriting and poor scans may contain errors. The same applies to images and picture-only slides; photos without text and cloud-only images remain findable by their name. Text recognition for images can be switched off under *Settings → Indexing → Recognize text in images*. Excel dates appear as serial numbers. iWork documents are indexed without slide/sheet structure. Files larger than 50 MB (configurable) are skipped.

## ⚙️ How it works

```mermaid
flowchart TB
    A["📁 Folders"] --> B["🔎 Scanner<br/>date · size · SHA-256"]
    B --> C["📄 Extraction<br/>PDFKit · TextKit · XML · Spotlight · Vision"]
    C --> D["✂️ Chunking<br/>~1,000 chars · overlap"]
    D --> E["🧮 Embeddings<br/>bge-m3 via Ollama"]
    E --> F[("🗄️ SQLite index")]
    F --> G["⚡ Hybrid search<br/>vectors + FTS5 keywords"]
    G --> H["🔍 Search results"]
    G --> I["💬 RAG chat<br/>Ollama chat model"]
```

- **Scanner** — walks the enabled folders, skips hidden files, Office lock files, excluded folders (`node_modules`, `DerivedData`, `.Trash` …) and cloud placeholders (iCloud, Google Drive, OneDrive). Images are read with text recognition; all other files enter the index with their name only.
- **Change detection** — unchanged date and size → skipped; changed → hash check; same hash → only metadata updated.
- **Versioned processing** — every format has a processing version. When extraction improves (e.g. OCR), affected files are re-extracted automatically; they are only re-embedded if their extracted content actually changed.
- **Index** — one SQLite file with files, chunks and Float32 embeddings; each file is written atomically.
- **Search** — exact cosine similarity in memory (Accelerate) **plus** SQLite FTS5 keyword search, merged with Reciprocal Rank Fusion. Semantic-only hits need a minimum relevance; hits that contain the search terms verbatim are always kept. The file name is added as a third ranking; identical copies become one entry. Tip: put exact phrases in quotes.
- **Chat** — the best passages become numbered sources in a strict system prompt; answers stream from Ollama.

<details>
<summary>📁 Project structure</summary>

```
MacCortex/
├─ Package.swift                 Swift Package (macOS 14+, no external dependencies)
├─ Sources/CArchive/             Declarations for the libarchive built into macOS (ZIP export)
├─ Resources/Info.plist          Bundle info & permission texts
├─ scripts/
│  ├─ build-app.sh               Build, sign, install
│  └─ create-signing-identity.sh Local code-signing identity
├─ Sources/MacCortex/
│  ├─ App/                       App entry, settings, hotkey, menu bar, login item
│  ├─ Services/
│  │  ├─ Ollama/                 HTTP client, models, launcher
│  │  ├─ Ingestion/              Scanner, change detection, chunker, pipeline
│  │  │  └─ Extraction/          PDF, TextKit, ZIP/XML, Spotlight extractors
│  │  ├─ Storage/                SQLite wrapper & index store
│  │  ├─ Search/                 Vector index & search service
│  │  ├─ Chat/                   Retrieval, prompt building & history
│  │  └─ Collections/            Collections: store, finder, texts, overview (HTML · Markdown · PDF), export
│  ├─ ViewModels/                Observable controllers
│  └─ Views/                     SwiftUI (dashboard, search, chat, collections, settings)
└─ Tests/MacCortexTests/         Unit & optional integration tests
```

</details>

## 🔐 Data & privacy

| What | Where |
|---|---|
| 🗄️ Index (texts & embeddings) | `~/Library/Application Support/MacCortex/index.sqlite` |
| 💼 Collections and media collections (selection, descriptions, summaries, emergency folder entries, playlists) | `~/Library/Application Support/MacCortex/collections.sqlite` — kept when you reset the index |
| 💬 Chat history (questions, answers, cited passages) | `~/Library/Application Support/MacCortex/chats.sqlite` — kept when you reset the index |
| 📄 Overview PDF for viewing | temporary folder of macOS (`MacCortex-Übersicht`), removed at the next start |
| 📦 Export in progress | temporary folder of macOS (`MacCortex-Export`) with unencrypted copies — deleted as soon as the export is finished or cancelled |
| 🎬 Media library covers (downscaled) | `~/Library/Application Support/MacCortex/MediaArtwork` |
| ⚙️ Settings | macOS user defaults (`com.netlusche.MacCortex`) |
| 🤖 Models | managed by Ollama (`~/.ollama`) |

- No network access except to your local Ollama (`localhost:11434`) — and to the network drives of your media libraries through the shares of macOS; **Connect** mounts them only when you click it.
- **Only if you switch on film details from TMDb:** for each film, title and year from the file name are sent to `api.themoviedb.org`, posters come from `image.tmdb.org`. Paths, file names and documents never leave your Mac. The key is kept in the keychain. This product uses the TMDB API but is not endorsed or certified by TMDB.
- Text recognition (scans, images, picture-only slides) runs entirely on your Mac with Apple Vision.
- MacCortex **only reads** your files — it never changes, moves or deletes them.
- The app runs **without App Sandbox** so it can read your folders directly; macOS still asks before granting access to protected locations.
- 🔒 The collections and chat databases are not encrypted by MacCortex itself. Since an emergency folder contains contract numbers and contacts, turn on **FileVault** (*System Settings → Privacy & Security → FileVault*) — then it is protected together with your whole Mac.

## 🧹 Uninstall

<details>
<summary>Remove MacCortex completely</summary>

1. Switch off **Settings → General → Launch at Login** and quit MacCortex.
2. Delete the app (installed from the DMG it is in `/Applications`, built yourself in `~/Applications`):
   ```bash
   rm -rf ~/Applications/MacCortex.app /Applications/MacCortex.app
   ```
3. Delete the index, the collections and the chat history:
   ```bash
   rm -rf ~/Library/Application\ Support/MacCortex
   ```
4. Delete the settings:
   ```bash
   defaults delete com.netlusche.MacCortex
   ```
5. Remove the local signing identity:
   ```bash
   security delete-identity -c "MacCortex Local Signing"
   ```
6. Optional — reset granted folder permissions:
   ```bash
   tccutil reset All com.netlusche.MacCortex
   ```
7. Optional — remove the embedding model:
   ```bash
   ollama rm bge-m3
   ```

</details>

## 🩺 Troubleshooting

<details>
<summary><b>“Ollama nicht erreichbar” (Ollama not reachable)</b></summary>

Start Ollama (`open -a Ollama`) or use the **Start Ollama** button on the dashboard. With *auto-start* enabled (Settings → Ollama), MacCortex launches Ollama whenever you search, chat or sync. Check the address in the settings (default `http://localhost:11434`).
</details>

<details>
<summary><b>The hotkey does nothing</b></summary>

Another app may own the same shortcut — for example the **Gemini** app uses <kbd>⌥</kbd> <kbd>Space</kbd>, and macOS uses <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>Space</kbd> for the Finder search window. Pick another shortcut under **Settings → General**. Also make sure MacCortex is running (menu bar icon).
</details>

<details>
<summary><b>macOS keeps asking for folder access after updates</b></summary>

The app is probably signed ad hoc. Run `scripts/create-signing-identity.sh` once and reinstall with `scripts/build-app.sh --install --open`. Afterwards macOS recognises MacCortex as the same app across updates.
</details>

<details>
<summary><b>macOS asks for the keychain password at launch</b></summary>

At launch MacCortex reads the TMDb key from the keychain. If the app is signed with the local identity or ad hoc, the keychain treats every rebuild as a new app and asks once for your login password — **Always Allow** then holds until the next rebuild. An Apple Development certificate fixes this for good (see [Installation](#-installation)): the keychain then recognises MacCortex by its team ID.
</details>

<details>
<summary><b>An image isn’t found (by its text)</b></summary>

Check *Settings → Indexing → Recognize text in images*. Images that are only in the cloud are read once they are downloaded; until then you find them by their name. Photos without recognisable text can likewise be found by their name only. Vision often doesn’t recognise handwriting and very small print reliably.
</details>

<details>
<summary><b>Files are listed as “Nur in der Cloud” (cloud only)</b></summary>

These are placeholders from iCloud Drive, Google Drive or OneDrive that are not downloaded. MacCortex deliberately does not trigger downloads. Download the files in Finder (or turn off *Optimise Mac Storage*) and sync again. You can still find them by their name — in search and in the chat.
</details>

<details>
<summary><b>PDFs are listed as “Kein Text” (no text)</b></summary>

Since v0.2 scanned pages are recognised with OCR automatically. Files still listed here contain no recognisable text (e.g. photos, empty pages) or exceed 150 scanned pages — only the first 150 are recognised.
</details>

<details>
<summary><b>“Index passt nicht zum Embedding-Modell” (index doesn't match the embedding model)</b></summary>

The index was built with a different embedding model. Vectors of different models are not comparable — choose **Rebuild** on the dashboard (or switch back to the previous model).
</details>

## 🛠️ Development

```bash
swift test
```

```bash
MACCORTEX_INTEGRATION=1 swift test --filter Integration
```

```bash
MACCORTEX_REPORT_FOLDER=~/path/to/test-folder swift test --filter ExtractionReport
```

| Command / variable | Purpose |
|---|---|
| `swift test` | Unit tests (no Ollama needed) |
| `MACCORTEX_INTEGRATION=1` | Tests against your local Ollama |
| `MACCORTEX_REPORT_FOLDER=…` | Extraction report → `build/extraction-report.md`, plus end-to-end indexing, search quality and chat tests |
| `MACCORTEX_CHAT_MODEL=…` | Chat model for the integration test (default `gemma4-64k`) |
| `scripts/build-app.sh [debug] [--install] [--open]` | Build the app bundle (without `--install` it stays in `build/`) |
| `MACCORTEX_SIGN_IDENTITY=…` | Sign with another identity (e.g. Developer ID) |
| `scripts/make-dmg.sh` | Build the app and package it as `build/MacCortex-<version>.dmg` |
| `swift scripts/make-icon.swift` | Redraw the app icon and write `Resources/AppIcon.icns` (only needed when the icon changes) |

## 🗺️ Roadmap

**v0.1 — MVP** ✅
- [x] Ollama integration with on-demand start
- [x] Multi-format ingestion with incremental sync
- [x] Semantic search with Finder integration
- [x] RAG chat with citations
- [x] Global hotkey, menu bar, launch at login

**v0.2 — v0.6** ✅
- [x] 🔀 Hybrid search (semantic + keyword, SQLite FTS5)
- [x] 🔄 Extraction versioning — automatic re-processing after improvements
- [x] 👁️ OCR for scanned PDFs (Vision)
- [x] 🎯 In-app preview that jumps to the matching passage
- [x] 💼 **Collections** — gather matching documents, review them and export them with an overview file; collections are saved and can be refreshed later
  - [x] 📁 Topic collections — for any topic you choose (e.g. “Agile project management”), overview with a document list and a summary with source references; encrypted or unencrypted export
  - [x] 🆘 Emergency folder — important personal documents by category and subcategory, overview with contract details and contacts; encrypted export (disk image or ZIP) with a folder per category
  - [x] 📁 Search scope — search collections and individual categories only in specific folders
- [x] 🗂️ Persistent chat history — searchable, pin chats, delete several at once
- [x] 🌍 English UI — follows the system language, switchable in the settings
- [x] 🎨 App icon
- [x] 🔠 Better readability — review font sizes in dialogs and hints, small text one step larger

**v0.7 — v0.10** ✅

_Always up-to-date index_
- [x] 🔄 Automatic sync — changes in the indexed folders are picked up while the app runs; only changed files are re-indexed
- [x] 📦 Move and rename without re-computing — existing results are reused based on the file content

_Preview_
- [x] 🔎 Large preview — an “Enlarge” button or a double-click on the preview header opens a large view on top of the app, with the passage highlighted and buttons for Open, Reveal in Finder and Add to a Collection; <kbd>Esc</kbd> closes it

_Chat understands folders and collections_
- [x] 📂 Folder questions in chat — e.g. “Which folders do I need for an emergency folder?”; the chat gets an overview of matching folders with hit counts and sample files and only names folders that actually exist; sources show their folder path
- [x] 💼 Limit the chat to a collection or specific folders
- [x] ➕ “Add to collection” — right-click documents in Search and Chat; for emergency folders choose category and subcategory (or create new ones)
- [x] 💬 Better follow-up questions in chat — recognise a new topic, reuse the previous answer’s sources
- [x] 📤 Export a chat as Markdown or PDF

_Search_
- [x] 🔍 Filters for file type, folder and time range
- [x] 🧲 “Similar documents” — right-click a result

**v0.11** ✅

_Media libraries_ 🎬
- [x] Music and films from local folders and network drives — one entry per album or film with all locations, searchable offline, Connect, audio-track languages, “Films”/“Music” filters, title matches, preview with cover and track list, playback in VLC
- [x] TMDb enrichment for films (genres, plot, poster, original language, director, cast, German and English titles as one entry) — optional

_Music in the chat_ 🎧
- [x] Music suggestions from your own collection — by genre, artist, decade, samplers, best-ofs and singles (“some new wave”, “the best heavy metal albums”, “Which singles do I have?”)
- [x] Song recommendations — single tracks from the albums’ track lists, playable right from the answer and highlighted in the preview
- [x] Answers in the language of the question, covers right away, “list them all” as a follow-up

_Media collections_ 🎵
- [x] Music playlists and film collections — add by right-click or “Save as Playlist” in the chat, arrange freely, play in VLC
- [x] Export as M3U8, CSV and PDF

**v0.12** ✅

_Films in the chat_ 🎬
- [x] Film suggestions from your own library — by genre, director, cast, decade, rating and mood, in English and German; “watch …” questions work without the word “film”
- [x] Posters and ▶︎ below the answer, “Save as Film Collection”, “Search Your Films Instead” for questions that could also mean books

_Media everywhere_ 📀
- [x] Albums and films among the sources of any answer with cover or poster and ▶︎
- [x] Chat export with titles and covers or posters instead of paths
- [x] TMDb finds more films (titles with umlauts, extras in file names); *Check Films* also lists films without a match
- [x] New screenshots and demo video (16:9)

**v0.13** ✅

_Find everything_ 🔎
- [x] Search by file name — also for images, archives, e-books and cloud-only files; clear name matches right at the top
- [x] Typos in file names are tolerated (“Sheat” → “Sheet”), correctly spelled words stay exact
- [x] 🖼️ OCR for image files (JPEG, PNG, HEIC, TIFF, WebP …) and for picture-only slides — can be switched off
- [x] Identical copies as one entry with their other locations — the local copy first (search, chat, similar documents, collections)
- [x] The chat finds files whose content isn’t read by their name and names every location of a file when asked

_Under the hood_
- [x] Signing with an Apple Development certificate — no keychain prompt after every rebuild

_Smaller improvements_
- [x] TMDb plot and genres in the app’s language (previously always German)
- [x] Notice that switching the language rewrites the media profiles
- [x] The header of album, film and song lists in the chat no longer wraps in narrow columns

**Media libraries — next** 🎬
- [ ] Local model adds missing and finer music genres and moods (“calm”) and fills in films without a TMDb match
- [ ] Complete overview as PDF and CSV
- [ ] Apple Music library as a source (play counts, ratings)

**Later**
- [ ] 📚 E-book library (EPUB, also PDF) as its own media library — books among your other documents keep counting (separate plan)
- [ ] 🎧 Audiobooks as their own media library
- [ ] 🔎 Find gaps in your music collection (“Which Depeche Mode albums am I missing?”) — compared with a discography from an external source (e.g. MusicBrainz)
- [ ] 🗂️ Folder questions without a topic (“Which folders are there?”) — overview of the top folder levels with file counts
- [ ] 🗃️ Rank archive and storage folders lower in folder questions — only if they get in the way in practice
- [ ] 📌 Chat history: set pinned chats apart more clearly from the rest of the history
- [ ] 🧮 Lower memory use of the search index (more compact number format) — only once it becomes noticeable
- [ ] 📧 Google Workspace (Mail & Calendar via OAuth 2)
- [ ] ✅ Apple Reminders (EventKit) & 🗒️ Apple Notes
- [ ] 🛠️ Chat with tools (tool calling) — the model explores folders and the index on its own. ⚠️ Risk: with local models much slower and less reliable (wrong or made-up tool calls, long response times) and a larger rework of the chat — only if folder questions turn out not to be enough

## 📦 Distribution (maintainers)

For distribution outside your own Mac (e.g. as a `.dmg` download) MacCortex needs to be signed with a **Developer ID** and **notarized** by Apple (Apple Developer Program). Running without App Sandbox is fine outside the Mac App Store. The build script already accepts another identity via `MACCORTEX_SIGN_IDENTITY` (without it, it uses an available Apple Development certificate, otherwise the local identity); `scripts/make-dmg.sh` creates the disk image. Hardened runtime and notarization are still to come.

**Translations:** texts in the code are English and serve as keys of the String Catalog `Resources/Localizable.xcstrings`; German is the translation (`Resources/de.lproj/InfoPlist.strings` for the permission texts). `scripts/build-app.sh` compiles the catalog into the app. After adding or changing texts, run `scripts/l10n.py sync` (builds, adds new texts to the catalog and lists missing translations), add the German values (in Xcode or with `scripts/l10n.py set`) and check with `scripts/l10n.py check`; `swift test` also verifies the catalog.

## 📜 License

MacCortex is released under the [MIT License](LICENSE).

<div align="center">
<sub>Built with Swift, SwiftUI and ❤️ for local-first software.</sub>
</div>
