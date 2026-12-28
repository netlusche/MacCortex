import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(OllamaController.self) private var ollama
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(LoginItem.self) private var loginItem
    @Environment(ChatController.self) private var chat
    @Environment(IndexingController.self) private var indexing
    @Environment(MediaController.self) private var media
    @State private var exclusionsText = ""
    @State private var confirmDeleteChats = false
    @State private var language = AppLanguage.stored

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section("General") {
                Picker("Language", selection: $language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(verbatim: language.title).tag(language)
                    }
                }
                .onChange(of: language) { AppLanguage.store(language) }

                if language.effectiveLocalization != AppLanguage.running {
                    HStack {
                        Text("The new language takes effect after MacCortex restarts.")
                        Spacer()
                        Button("Restart Now") { AppLanguage.relaunch() }
                    }
                    .font(.hint)
                    // Steckbriefe der Mediatheken stehen in der App-Sprache – nach dem Neustart werden sie neu geschrieben.
                    if indexing.stats.mediaProfileCount > 0 {
                        Text("The profiles of your \(indexing.stats.mediaProfileCount) albums and films will then be rewritten in the new language – this takes a few minutes.")
                            .font(.hint)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Picker("Search Shortcut", selection: $settings.hotKey) {
                    ForEach(HotKeyShortcut.allCases) { shortcut in
                        Text(shortcut.title).tag(shortcut)
                    }
                }
                .onChange(of: settings.hotKey) { coordinator.applyHotKey() }

                if SystemShortcuts.conflict(for: settings.hotKey) {
                    Label("This shortcut is already used by a system shortcut on your Mac (System Settings → Keyboard → Keyboard Shortcuts).", systemImage: "exclamationmark.triangle")
                        .font(.hint)
                        .foregroundStyle(.orange)
                } else if !coordinator.hotKeyRegistered {
                    Label("The shortcut could not be registered – another app is probably using it.", systemImage: "exclamationmark.triangle")
                        .font(.hint)
                        .foregroundStyle(.orange)
                }

                Text("Other apps (e.g. Gemini, Raycast, Alfred) can use the same shortcut. If it doesn’t respond, choose another one.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Launch at Login", isOn: Binding(
                    get: { loginItem.isEnabled || loginItem.needsApproval },
                    set: { loginItem.setEnabled($0) }
                ))

                if loginItem.needsApproval {
                    HStack {
                        Text("macOS still needs to allow MacCortex to launch.")
                        Spacer()
                        Button("Open Login Items") { loginItem.openSystemSettings() }
                    }
                    .font(.hint)
                }
                if let error = loginItem.lastError {
                    Text(error)
                        .font(.hint)
                        .foregroundStyle(.orange)
                }
                if loginItem.isRunningFromBuildFolder {
                    Text("Tip: To launch at login, install MacCortex to ~/Applications with “scripts/build-app.sh --install” and start it from there.")
                        .font(.hint)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Show in Dock", isOn: $settings.showInDock)
                    .onChange(of: settings.showInDock) { coordinator.applyDockPolicy() }

                Text("When launched at login, MacCortex opens no window and doesn’t start Ollama until you search or chat. The menu bar icon always stays visible.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Ollama") {
                TextField("Address", text: $settings.ollamaBaseURLString, prompt: Text(verbatim: "http://localhost:11434"))
                    .onSubmit { Task { await ollama.refreshStatus() } }

                Toggle("Start Ollama automatically when needed", isOn: $settings.autoStartOllama)
                    .disabled(!ollama.canLaunch)

                Text("Starts the Ollama app when you open MacCortex or when you search, chat or sync – never in the background. MacCortex doesn’t quit Ollama.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Indexing") {
                Toggle("Sync folders automatically", isOn: $settings.autoSync)
                    .onChange(of: settings.autoSync) { _, isOn in
                        indexing.updateWatching()
                        // Änderungen aus der Zeit, in der der Schalter aus war, gleich nachholen.
                        if isOn { indexing.requestAutoSync() }
                    }

                Text("Changes in the indexed folders are picked up while MacCortex is running – about 30 seconds after the last change. Waits while Ollama isn’t running or Low Power Mode is on.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("Excluded Folders", text: $exclusionsText, prompt: Text(verbatim: "node_modules, DerivedData"))
                    .onSubmit(applyExclusions)

                Toggle("Recognize text in images", isOn: $settings.recognizeImageText)

                Text("Reads the text in photos of documents, screenshots and other images on this Mac (Apple Vision). Images without text, or only in the cloud, are found by their file name. Scanned PDF pages and picture-only slides are always recognized.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Stepper(value: $settings.maxFileSizeMB, in: 5...500, step: 5) {
                    LabeledContent("Maximum File Size", value: "\(settings.maxFileSizeMB) MB")
                }

                Text("Separate folder names with commas and confirm with ⏎. Hidden files and Office lock files are always skipped. Changes apply from the next sync.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Media Libraries") {
                Picker("Preferred Film Version", selection: $settings.filmVersionPreference) {
                    Text("Original Version").tag(FilmVersionPreference.original)
                    Text("German").tag(FilmVersionPreference.german)
                    Text("English").tag(FilmVersionPreference.english)
                }
                .onChange(of: settings.filmVersionPreference) { _, _ in media.filmPreferenceChanged() }

                Text("Decides which version of a film is listed first and played. All versions stay visible. “Original Version” prefers films from media libraries marked as original version. A language word in the search (e.g. “Control German”) applies to that search only.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Film Details from TMDb") {
                TMDbSettings()
            }

            Section("Chat History") {
                Toggle("Save Chats", isOn: $settings.saveChats)

                HStack {
                    Text(chatCountText)
                    Spacer()
                    Button("Delete All Chats …", role: .destructive) { confirmDeleteChats = true }
                        .disabled(chat.chats.isEmpty)
                }

                Text("When off, new questions and answers aren’t saved; existing chats remain. Chats are stored only on this Mac, unencrypted like the index – protect your Mac with FileVault.")
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .modifier(CappedHeight(maxHeight: CappedHeight.screenLimit))
        .onAppear {
            exclusionsText = settings.excludedFolderNames.joined(separator: ", ")
            loginItem.refresh()
        }
        .onDisappear(perform: applyExclusions)
        .task { await chat.loadChats() }
        .confirmationDialog("Delete All Chats?", isPresented: $confirmDeleteChats) {
            Button("Delete All", role: .destructive) {
                Task { await chat.deleteAll(keepingPinned: false) }
            }
            if pinnedChatCount > 0 && pinnedChatCount < chat.chats.count {
                Button("Delete All Except Pinned", role: .destructive) {
                    Task { await chat.deleteAll(keepingPinned: true) }
                }
            }
        } message: {
            Text("Deleted chats can’t be restored. Your files remain unchanged.")
        }
    }

    private var pinnedChatCount: Int { chat.chats.filter(\.isPinned).count }

    private var chatCountText: String {
        let count = chat.chats.count
        let total = count == 1 ? String(localized: "1 chat saved") : String(localized: "\(count) chats saved")
        return pinnedChatCount > 0 ? String(localized: "\(total), \(pinnedChatCount) of them pinned") : total
    }

    private func applyExclusions() {
        let names = exclusionsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for name in names where !unique.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            unique.append(name)
        }
        if unique != settings.excludedFolderNames {
            settings.excludedFolderNames = unique
        }
        exclusionsText = unique.joined(separator: ", ")
    }
}

// MARK: - Höhe begrenzen

/// Das Fenster übernimmt die natürliche Höhe der Einstellungen, höchstens aber `maxHeight` –
/// darüber scrollt das Formular. Wichtig bei kleinen Bildschirmen (z. B. 13-Zoll mit Skalierung „Standard“).
private struct CappedHeight: ViewModifier {
    let maxHeight: CGFloat

    func body(content: Content) -> some View {
        CappedHeightLayout(maxHeight: maxHeight) { content }
    }

    /// Bildschirmhöhe ohne Menüleiste und Dock, abzüglich Titelleiste und etwas Rand.
    @MainActor static var screenLimit: CGFloat {
        (NSScreen.main?.visibleFrame.height ?? 800) - 80
    }
}

private struct CappedHeightLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Filmangaben von TMDb: Schalter, Schlüssel (Schlüsselbund), Hinweis zum Datenschutz und Pflichthinweis.
private struct TMDbSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MediaController.self) private var media
    @State private var key = ""
    @State private var isChecking = false
    @State private var status: (ok: Bool, text: String)?

    var body: some View {
        @Bindable var settings = settings
        Toggle("Load film details from TMDb", isOn: $settings.tmdbEnabled)
            .onChange(of: settings.tmdbEnabled) { _, isOn in if isOn { media.requestFilmEnrichment() } }

        HStack {
            SecureField("TMDb Key", text: $key, prompt: Text(media.hasTMDbKey ? "Saved in the keychain" : "API key or read access token"))
                .onSubmit(saveKey)
            if isChecking {
                ProgressView().controlSize(.small)
            } else {
                Button("Save and Check", action: saveKey)
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        if let status {
            Label(status.text, systemImage: status.ok ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.hint)
                .foregroundStyle(status.ok ? .green : .orange)
        }

        Text("Genres, plot, posters, original language, director and cast for your films – and German and English versions become one entry. Only title and year are sent to TMDb, never paths. You get a free key in your TMDb account under Settings → API.")
            .font(.hint)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 12) {
            Link("Get a TMDb Key", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
            Link(destination: URL(string: "https://www.themoviedb.org")!) { Text(verbatim: "themoviedb.org") }
        }
        .font(.hint)
        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
            .font(.hint)
            .foregroundStyle(.secondary)
    }

    private func saveKey() {
        let value = key
        isChecking = true
        Task {
            let error = await media.saveTMDbKey(value)
            isChecking = false
            if let error {
                status = (false, error)
            } else {
                key = ""
                status = (true, String(localized: "Key saved and accepted by TMDb."))
            }
        }
    }
}
