import SwiftUI

/// Nach der Ordnerwahl: Name, Art und – bei Filmen – Sprache der Mediathek.
struct AddMediaLibrarySheet: View {
    @Environment(MediaController.self) private var media
    @Environment(\.dismiss) private var dismiss
    let folder: URL

    @State private var name: String
    @State private var kind: MediaLibraryKind
    @State private var language: String?

    init(folder: URL) {
        self.folder = folder
        let folderName = folder.lastPathComponent
        _name = State(initialValue: folderName)
        _kind = State(initialValue: MediaController.guessedKind(forFolderName: folderName))
        _language = State(initialValue: MediaController.guessedLanguage(forFolderName: folderName))
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Media Library")
                .font(.headline)

            Form {
                TextField("Name", text: $name)
                Picker("Contents", selection: $kind) {
                    Text("Music").tag(MediaLibraryKind.music)
                    Text("Films").tag(MediaLibraryKind.films)
                }
                .pickerStyle(.segmented)
                if kind == .films {
                    Picker("Language (if uniform)", selection: $language) {
                        Text("Mixed / Unknown").tag(String?.none)
                        Text("Original Version").tag(String?.some(MediaLibrary.originalVersion))
                        Text("German").tag(String?.some("de"))
                        Text("English").tag(String?.some("en"))
                    }
                    .help("“Original Version”: the films are in their original language. German or English: used for files that don’t reveal their audio tracks (e.g. AVI, MKV).")
                }
                LabeledContent("Folder") {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.columns)

            Text(kind == .music
                 ? "Expected layout: Artist/Album/Tracks. MacCortex reads the folder list and the tags of one track per album – your files remain unchanged."
                 : "Expected names: “Title (Year).mp4” or one folder per film. The version in the app’s language is listed first.")
                .font(.hint)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    let (name, kind, language) = (trimmedName, kind, language)
                    dismiss()
                    Task { await media.add(url: folder, name: name, kind: kind, language: language) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
