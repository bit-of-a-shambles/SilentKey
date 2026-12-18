import SwiftUI

struct OptionsView: View {
    @ObservedObject var studio: Studio
    let section: Panel
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var deletePhrase: String?
    @State private var removal: ModelPack?

    private var title: String {
        switch section {
        case .settings: return "Settings"
        case .download: return "English dictation"
        case .phrases: return "My phrases"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.disabled(studio.busy)
                    .buttonStyle(.bordered)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !studio.panelError.isEmpty {
                        Text(studio.panelError).foregroundStyle(Ink.warm)
                    }
                    if section == .phrases {
                        phrases
                    } else {
                        model
                        if section == .settings {
                            Divider()
                            wording
                            Divider()
                            shortcuts
                            Divider()
                            Text("Privacy").font(.headline)
                            Text("Video stays in memory during each take. SilentKey does not use a microphone, upload drafts or keep a transcript history. Copy puts the text on your system clipboard. Your saved phrases contain labels and lip measurements.")
                            Text("The camera runs only during capture. Use this with your own face. Always review the result before relying on it.")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .background(Ink.background)
        .tint(Ink.mint)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(width: 495, height: 540)
        #endif
        .confirmationDialog(removal == .wording ? "Remove the local language model?" : "Remove the English model?",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            titleVisibility: .visible, presenting: removal) { pack in
            Button("Remove model", role: .destructive) { studio.removeModel(pack) }
        }
        .confirmationDialog("Delete this phrase and all its examples?", isPresented: Binding(
            get: { deletePhrase != nil }, set: { if !$0 { deletePhrase = nil } }
        ), titleVisibility: .visible, presenting: deletePhrase) { item in
            Button("Delete phrase", role: .destructive) { studio.forget(item) }
        }
    }

    @ViewBuilder private var model: some View {
        Label("Auto-AVSR  ·  English", systemImage: "text.bubble")
            .font(.headline)
        Text("This optional 203 MB model reads short phrases on your device. Words that look alike, names and numbers are easy to confuse.")
        Text("For non-commercial research only. The model has separate terms from the app. Downloading contacts Hugging Face and its file hosts. The app checks both files before use.")
            .foregroundStyle(Ink.soft)
        if let source = URL(string: ModelPack.english.source) {
            Link("Model details and licence", destination: source)
        }
        if studio.installed {
            installedRow(.english)
        } else if studio.downloading == .english {
            downloadRow
        } else {
            Button("Download for research") { studio.install(.english) }
                .buttonStyle(ActionStyle()).disabled(studio.busy)
        }
        if section == .download && !studio.busy {
            Button("Use my own phrases without a download") {
                studio.change(.phrases)
                dismiss()
            }.buttonStyle(.plain).foregroundStyle(Ink.mint)
        }
    }

    private func installedRow(_ pack: ModelPack) -> some View {
        HStack {
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.mint)
            Spacer()
            Button("Remove", role: .destructive) { removal = pack }
                .disabled(studio.busy).buttonStyle(.bordered)
        }
    }

    private var downloadRow: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text("Downloading and checking…")
            Spacer()
            Button("Cancel") { studio.cancelInstall() }.buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var wording: some View {
        Label("Local suggestions", systemImage: "text.magnifyingglass").font(.headline)
        Text("Qwen2.5 1.5B uses alternative lip readings to suggest small edits to English dictation. The draft keeps the original unless you choose a suggestion.")
        Text("Suggestions can contain extra or incorrect words. A trial on 20 clips found one fewer word error overall. Check each suggestion before choosing it.")
            .foregroundStyle(Ink.soft)
        Text("Optional 1.12 GB download from Hugging Face. The model runs offline and needs extra memory. Phones with less memory may take longer or run out of memory.")
            .foregroundStyle(Ink.soft)
        if let source = URL(string: ModelPack.wording.source) {
            Link("Language model details and licence", destination: source)
        }
        if studio.wordingInstalled {
            installedRow(.wording)
            if studio.installed {
                Toggle("Check wording on this device", isOn: $studio.wordingEnabled)
                    .disabled(studio.busy)
                if studio.wordingEnabled {
                    Toggle("Use the last 160 characters of my draft", isOn: $studio.useDraft)
                        .disabled(studio.busy)
                    #if os(macOS)
                    Text("Dictation with suggestions stays in the draft for review. Using the Mac shortcut turns off draft context until you clear the draft.")
                        .foregroundStyle(Ink.soft)
                    #endif
                }
            } else {
                Text("Reinstall the English model to use suggestions.")
            }
        } else if studio.downloading == .wording {
            downloadRow
        } else if studio.installed {
            Button("Download Qwen · 1.12 GB") { studio.install(.wording) }
                .buttonStyle(ActionStyle()).disabled(studio.busy)
        } else {
            Text("Install the English model first to use suggestions.").foregroundStyle(Ink.soft)
        }
    }

    @ViewBuilder private var shortcuts: some View {
        #if os(macOS)
        Text("Mac shortcut").font(.headline)
        Toggle("Hold Option + Space in any app", isOn: $studio.shortcutEnabled)
        if studio.shortcutEnabled {
            if !studio.registered {
                Text("Could not register Option + Space. Check other shortcuts, then switch this setting off and back on.")
                    .foregroundStyle(Ink.warm)
            }
            Toggle("Insert the result in the original text field", isOn: $studio.insertEnabled)
            if studio.insertEnabled {
                Text("An unreviewed result may be inserted in a supported text field. This requires Accessibility. If the field or cursor changes, the words stay in the draft.")
                if studio.wordingEnabled {
                    Text("With local suggestions on, direct insertion only applies to My phrases.")
                        .foregroundStyle(Ink.warm)
                }
                Button("Request Accessibility permission") { InsertionTarget.requestPermission() }
                    .buttonStyle(.bordered)
            } else {
                Text("Release the keys to add a reading to the draft. The menu bar icon changes when the camera finds your face.")
                    .foregroundStyle(Ink.soft)
            }
        }
        #else
        Text("Shortcuts and the Action button").font(.headline)
        Text("Look for Start silent dictation in Shortcuts. Assign it to your Action button or Home Screen. Finish in this app, check the draft, then copy and paste it where you want it.")
        #endif
    }

    @ViewBuilder private var phrases: some View {
        Text("Pick a few short phrases with noticeably different mouth movements. Teach two or three examples of each. Start and end with your lips at rest.")
        Text("Only your labels and two movement measurements per frame are saved locally. Keep up to 20 phrases and the latest four examples of each.").foregroundStyle(Ink.soft)
        TextField("New phrase", text: $label)
            .textFieldStyle(.roundedBorder)
            .onSubmit { studio.teach(label) }
        Button("Teach this phrase") { studio.teach(label) }
            .buttonStyle(ActionStyle())
            .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || label.count > 120)
        if label.count > 120 { Text("Use 120 characters or fewer.").foregroundStyle(Ink.warm) }
        ForEach(studio.book.labels, id: \.self) { item in
            VStack(alignment: .leading, spacing: 8) {
                Text(item).font(.headline)
                HStack {
                    Text("\(studio.book.count(for: item)) of 4").foregroundStyle(Ink.soft)
                    Spacer()
                    Button("Teach again") { studio.teach(item) }.buttonStyle(.bordered)
                    Button(role: .destructive) { deletePhrase = item } label: {
                        Image(systemName: "trash").frame(width: 35, height: 35)
                    }.buttonStyle(.plain).foregroundStyle(Ink.warm)
                        .accessibilityLabel("Delete \(item)")
                }
            }.padding(14).background(Ink.card, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
