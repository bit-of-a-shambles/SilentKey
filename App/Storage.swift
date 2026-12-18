import Foundation
import CryptoKit

/// Only the model installer makes network requests. Neither the models nor
/// the user's phrase templates live inside the source tree.
enum LocalFiles {
    static let root = URL.applicationSupportDirectory.appendingPathComponent("SilentKey", isDirectory: true)
    static let phrases = root.appendingPathComponent("phrases.json")

    static func prepare() throws {
        var folder = root
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)
    }

    static func load() throws -> PhraseBook {
        guard FileManager.default.fileExists(atPath: phrases.path) else { return PhraseBook() }
        return try JSONDecoder().decode(PhraseBook.self, from: Data(contentsOf: phrases))
    }

    static func save(_ book: PhraseBook) throws {
        try prepare()
        let data = try JSONEncoder().encode(book)
        #if os(iOS)
        try data.write(to: phrases, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: phrases, options: .atomic)
        #endif
    }
}

/// The two installations have independent lifetimes. Installing English never
/// downloads the language model, and removing either leaves personal phrases intact.
enum ModelPack: Sendable {
    case english, wording

    var folder: URL {
        LocalFiles.root.appendingPathComponent(self == .english ? "English-v1" : "Wording-v1",
                                               isDirectory: true)
    }

    var source: String {
        switch self {
        case .english: return "https://huggingface.co/eschmechel/auto-avsr-lrs3-vsr-int8-onnx"
        case .wording: return "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF"
        }
    }

    var revision: String {
        switch self {
        case .english: return "9359b251b8d9b8e2d63bada99013bb92eee3b087"
        case .wording: return "91cad51170dc346986eccefdc2dd33a9da36ead9"
        }
    }

    struct Asset {
        let name: String
        let size: UInt64
        let digest: String
    }

    static let qwen = Asset(name: "qwen2.5-1.5b-instruct-q4_k_m.gguf", size: 1_117_320_736,
                            digest: "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e")
    var assets: [Asset] {
        switch self {
        case .english:
            return [
                Asset(name: EnglishReader.tokens, size: 78_452,
                      digest: "97f0f20cfebadaf51f7cdb9e7a26835fa0fbd6a956701434e899a4f9934d979c"),
                Asset(name: EnglishReader.file, size: 203_357_712,
                      digest: "da02d72ee472eb3d7d50f7dd309bfe81973acb4cac8bb770dd86aa97872f195b")
            ]
        case .wording:
            return [Self.qwen]
        }
    }

    var installed: Bool {
        assets.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.name).path) }
    }
}

actor Recogniser {
    private var english: EnglishReader?
    private var language: ContextReader?

    // Avoid keeping both sets of weights resident on smaller phones.
    private var loadSeparately: Bool {
        #if os(iOS)
        return ProcessInfo.processInfo.physicalMemory < 6_000_000_000
        #else
        return false
        #endif
    }

    private func verify(_ url: URL, _ asset: ModelPack.Asset) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.seekToEnd() == asset.size else {
            throw ReadingError("The model file is incomplete or has changed. Download it again.")
        }
        try file.seek(toOffset: 0)
        var hash = SHA256()
        // Drain any temporary Foundation buffers between chunks, especially
        // when checking the 1.12 GB language model on a phone.
        while true {
            try Task.checkCancellation()
            let more = try autoreleasepool { () throws -> Bool in
                guard let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty else { return false }
                hash.update(data: chunk)
                return true
            }
            if !more { break }
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == asset.digest else {
            throw ReadingError("Model verification failed. Remove the model and download it again.")
        }
    }

    func install(_ pack: ModelPack) async throws {
        try LocalFiles.prepare()
        let fm = FileManager.default
        let folder = LocalFiles.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 1_800
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for asset in pack.assets {
            try Task.checkCancellation()
            let address = "\(pack.source)/resolve/\(pack.revision)/\(asset.name)"
            guard let url = URL(string: address) else { throw ReadingError("Invalid model URL.") }
            let (temp, response) = try await session.download(from: url)
            defer { try? fm.removeItem(at: temp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.url?.scheme == "https" else {
                throw ReadingError("The model host could not deliver the file. Try again later.")
            }
            try verify(temp, asset)
            try fm.moveItem(at: temp, to: folder.appendingPathComponent(asset.name))
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: pack.folder.path) { try remove(pack) }
        try fm.moveItem(at: folder, to: pack.folder)
    }

    func remove(_ pack: ModelPack) throws {
        unload()
        if FileManager.default.fileExists(atPath: pack.folder.path) {
            try FileManager.default.removeItem(at: pack.folder)
        }
    }

    func unload() {
        english = nil
        language = nil
    }

    func readings(_ frames: [CameraFrame], using book: PhraseBook?) throws -> [Reading] {
        let clip = try Clip(frames)
        if let book { return [Reading(text: try book.recognise(clip.points), logProbability: 0)] }
        let crops = try clip.mouthPixels()
        if loadSeparately { language = nil }
        if english == nil {
            let pack = ModelPack.english
            for asset in pack.assets {
                try verify(pack.folder.appendingPathComponent(asset.name), asset)
            }
            english = try EnglishReader(directory: pack.folder)
        }
        guard let english else { throw ReadingError("Install the English model first.") }
        return try english.readings(crops)
    }

    func corrected(_ options: [Reading], context: String) throws -> [String] {
        try Task.checkCancellation()
        if loadSeparately { english = nil }
        defer { if loadSeparately || Task.isCancelled { language = nil } }
        if language == nil {
            let asset = ModelPack.qwen
            let url = ModelPack.wording.folder.appendingPathComponent(asset.name)
            try verify(url, asset)
            try Task.checkCancellation()
            language = try ContextReader(model: url)
        }
        guard let language else { throw ReadingError("Install the local wording model first.") }
        try Task.checkCancellation()
        let results = [try language.suggestion(options, context: context)]
        guard let best = results.first, !best.isEmpty else {
            throw ReadingError("The language model returned no wording.")
        }
        return results
    }
}
