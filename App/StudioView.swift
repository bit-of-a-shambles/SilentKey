import SwiftUI

enum Ink {
    static let background = Color(red: 0.049, green: 0.063, blue: 0.078)
    static let card = Color(red: 0.087, green: 0.108, blue: 0.126)
    static let soft = Color(red: 0.66, green: 0.72, blue: 0.75)
    static let mint = Color(red: 0.61, green: 0.96, blue: 0.79)
    static let warm = Color(red: 1, green: 0.64, blue: 0.52)
    static let rule = Color.white.opacity(0.10)
}

/// The same two curves form the mark in the title and the camera guide.
struct LipMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        p.move(to: pt(0.04, 0.5))
        p.addCurve(to: pt(0.5, 0.22), control1: pt(0.25, 0.34), control2: pt(0.28, 0.02))
        p.addCurve(to: pt(0.96, 0.5), control1: pt(0.72, 0.02), control2: pt(0.75, 0.34))
        p.addCurve(to: pt(0.04, 0.5), control1: pt(0.74, 1.01), control2: pt(0.26, 1.01))
        p.move(to: pt(0.06, 0.5))
        p.addCurve(to: pt(0.94, 0.5), control1: pt(0.48, 0.5), control2: pt(0.52, 0.5))
        return p
    }
}

struct ActionStyle: ButtonStyle {
    var colour = Ink.mint
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Ink.background)
            .background(colour, in: RoundedRectangle(cornerRadius: 15))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct StudioView: View {
    @ObservedObject var studio: Studio
    @FocusState private var editing: Bool
    @State private var clearDraft = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                #if os(macOS)
                HStack(alignment: .top, spacing: 20) {
                    input.frame(maxWidth: .infinity)
                    draft.frame(maxWidth: .infinity)
                }
                #else
                input
                draft
                #endif
            }
            .padding(.horizontal, pageInset)
            .padding(.vertical, 22)
        }
        .background(Ink.background.ignoresSafeArea())
        .tint(Ink.mint)
        .preferredColorScheme(.dark)
        .buttonStyle(.plain)
        .sheet(item: $studio.panel) { section in
            OptionsView(studio: studio, section: section)
                .interactiveDismissDisabled(studio.busy)
        }
        .confirmationDialog("Clear the entire draft?", isPresented: $clearDraft, titleVisibility: .visible) {
            Button("Clear draft", role: .destructive) { studio.edit("") }
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }

    private var pageInset: CGFloat {
        #if os(macOS)
        28
        #else
        18
        #endif
    }
    private var header: some View {
        HStack(spacing: 10) {
            LipMark().stroke(Ink.mint, lineWidth: 2.6).frame(width: 34, height: 24)
            Text("SilentKey").font(.system(size: 23, weight: .semibold, design: .rounded))
            Spacer()
            #if os(macOS)
            if studio.registered {
                Text("Hold  ⌥ Space").font(.system(.callout, design: .monospaced))
                    .foregroundStyle(Ink.soft).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Ink.card, in: Capsule())
            }
            #endif
            Button { editing = false; studio.show(.settings) } label: {
                Image(systemName: "slider.horizontal.3").font(.title3)
                    .frame(width: 44, height: 44).background(Ink.card, in: Circle())
            }.accessibilityLabel("Settings").disabled(studio.busy)
        }
    }

    private var input: some View {
        VStack(spacing: 14) {
            Picker("Recognition mode", selection: Binding(get: { studio.mode }, set: { studio.change($0) })) {
                ForEach(InputMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.labelsHidden().pickerStyle(.segmented).disabled(studio.busy)
            finder
            if let teaching = studio.teaching {
                Text("Teaching “\(teaching)”").font(.headline).multilineTextAlignment(.center)
            }
            if studio.phase == .interpreting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(studio.checkingWording ? "Checking wording on this device…" : "Reading lips…")
                }.frame(minHeight: 50)
            } else {
                Button {
                    editing = false
                    studio.action()
                } label: {
                    Label(actionTitle, systemImage: actionSymbol)
                }
                .buttonStyle(ActionStyle(colour: studio.phase == .capturing ? Ink.warm : Ink.mint))
            }
            if studio.checkingWording {
                Button("Keep original lip reading") { studio.keepOriginal() }
                    .foregroundStyle(Ink.mint).frame(minHeight: 30)
            } else if studio.phase == .capturing || studio.teaching != nil {
                Button("Cancel") { studio.cancel() }.foregroundStyle(Ink.soft)
                    .frame(minHeight: 30)
            } else if studio.mode == .phrases && !studio.needsExamples {
                Button { studio.show(.phrases) } label: {
                    Label("Manage phrases (\(studio.book.labels.count))", systemImage: "list.bullet")
                }.disabled(studio.busy).frame(minHeight: 30)
            } else if studio.needsModel {
                Text("203 MB  ·  English  ·  Non-commercial research")
                    .font(.footnote).foregroundStyle(Ink.soft).multilineTextAlignment(.center)
            } else {
                Label(studio.canCheckWording ? "Local suggestions on" : "On device  ·  No microphone", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Ink.soft)
            }
            if !studio.message.isEmpty {
                Text(studio.message).font(.callout)
                    .foregroundStyle(studio.problem ? Ink.warm : Ink.soft)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var actionTitle: String {
        if studio.phase == .capturing { return studio.teaching == nil ? "Finish" : "Save example" }
        if studio.needsModel { return "Set up English dictation" }
        if studio.needsExamples { return "Teach a phrase" }
        if studio.teaching != nil { return "Record example" }
        return "Start camera"
    }
    private var actionSymbol: String {
        if studio.phase == .capturing { return "stop.fill" }
        if studio.needsModel { return "arrow.down.circle" }
        return studio.needsExamples ? "plus" : "video"
    }

    private var finder: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.11, green: 0.18, blue: 0.19), Ink.card],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image = studio.preview {
                GeometryReader { box in
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .frame(width: box.size.width, height: box.size.height)
                        .scaleEffect(x: -1, y: 1)
                }
            } else {
                VStack(spacing: 12) {
                    ZStack {
                        Image(systemName: "viewfinder").font(.system(size: 88, weight: .ultraLight))
                            .foregroundStyle(Ink.mint.opacity(0.53))
                        LipMark().stroke(Ink.mint, lineWidth: 3.2).frame(width: 55, height: 35)
                    }.accessibilityHidden(true)
                    if studio.phase == .idle {
                        Text(studio.needsModel ? "Mouth a sentence in silence" :
                             (studio.needsExamples ? "Train your own shortcuts" : "Face the camera in good light"))
                            .font(.headline).multilineTextAlignment(.center)
                    }
                }.padding(.horizontal, 14)
            }
            VStack {
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(studio.phase == .capturing ? Ink.warm : Ink.soft)
                            .frame(width: 7, height: 7)
                        Text(studio.phase == .capturing ? "LIVE" : "CAMERA OFF")
                    }.padding(9).background(.black.opacity(0.53), in: Capsule())
                    Spacer()
                    if studio.phase == .capturing {
                        Text(String(format: "%.1f / %.0f s", studio.elapsed, studio.limit))
                            .padding(9).background(.black.opacity(0.53), in: Capsule())
                    }
                }.font(.system(.caption, design: .monospaced, weight: .semibold))
                Spacer()
                if studio.phase == .capturing {
                    Text(studio.guidance).font(.callout.bold()).padding(10)
                        .foregroundStyle(studio.tracked ? Ink.mint : Ink.warm)
                        .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 14))
                        .multilineTextAlignment(.center)
                    ProgressView(value: min(1, studio.elapsed / studio.limit)).tint(Ink.mint)
                }
            }.padding(12)
        }
        #if os(macOS)
        .frame(height: 270)
        #else
        .frame(height: 242)
        #endif
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Ink.rule))
    }

    private var draft: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Draft").font(.title3.bold())
                Spacer()
                if editing {
                    Button("Done") { editing = false }.foregroundStyle(Ink.mint)
                } else if !studio.text.isEmpty {
                    Button("Clear") { clearDraft = true }.foregroundStyle(Ink.soft).disabled(studio.busy)
                }
            }
            ZStack(alignment: .topLeading) {
                if studio.text.isEmpty {
                    Text("Your words will appear here.").foregroundStyle(Ink.soft)
                        .padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { studio.text }, set: { studio.edit($0) }))
                    .focused($editing).scrollContentBackground(.hidden)
                    .font(.system(size: 20)).lineSpacing(4)
                    .disabled(studio.phase != .idle)
                    #if os(iOS)
                    .autocorrectionDisabled()
                    .frame(height: 120)
                    #else
                    .frame(height: 260)
                    #endif
            }
            if !studio.otherReadings.isEmpty {
                Text("OTHER READINGS").font(.caption.weight(.semibold)).foregroundStyle(Ink.soft)
                ForEach(studio.otherReadings, id: \.self) { choice in
                    Button { studio.select(choice) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                if choice == studio.suggestedReading {
                                    Text("Qwen suggestion").font(.caption.bold()).foregroundStyle(Ink.mint)
                                } else if choice == studio.choices.first {
                                    Text("Original lip reading").font(.caption.bold()).foregroundStyle(Ink.mint)
                                }
                                Text(choice).multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.left").foregroundStyle(Ink.mint)
                        }.padding(11).background(Ink.rule, in: RoundedRectangle(cornerRadius: 12))
                    }.disabled(studio.busy)
                }
            }
            Divider()
            HStack {
                Text("\(studio.text.split(whereSeparator: { $0.isWhitespace }).count) words")
                    .font(.callout).foregroundStyle(Ink.soft)
                Spacer()
                Button { studio.copy() } label: {
                    Label("Copy", systemImage: "doc.on.doc").font(.headline)
                        .padding(.horizontal, 17).frame(minHeight: 42)
                        .background(Ink.mint.opacity(0.12), in: Capsule())
                }.foregroundStyle(Ink.mint).disabled(studio.text.isEmpty || studio.busy)
                    .opacity(studio.text.isEmpty ? 0.48 : 1)
            }
        }
        .padding(18)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Ink.rule))
    }
}
