import Foundation

struct ReadingError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Construct and use this object on one serial queue or actor.
final class EnglishReader {
    static let file = "lipread_ctc.int8.onnx"
    static let tokens = "tokens.json"
    private let reader: OpaquePointer
    private let vocabulary: [String]

    init(directory: URL) throws {
        vocabulary = try JSONDecoder().decode([String].self,
            from: Data(contentsOf: directory.appendingPathComponent(Self.tokens)))
        guard vocabulary.count == 5049, vocabulary.first == "<blank>", vocabulary.last == "<eos>"
        else { throw ReadingError("The vocabulary does not match the model.") }
        var message = [CChar](repeating: 0, count: 1024)
        guard let handle = sk_open(directory.appendingPathComponent(Self.file).path, &message, 1024)
        else { throw ReadingError(String(cString: message)) }
        reader = handle
    }

    deinit { sk_close(reader) }

    func transcribe(_ crops: [UInt8]) throws -> [String] {
        Array(try readings(crops).prefix(3).map(\.text))
    }

    func readings(_ crops: [UInt8]) throws -> [Reading] {
        let frames = crops.count / (88 * 88)
        guard (1...500).contains(frames), crops.count == frames * 88 * 88
        else { throw ReadingError("The mouth crops have an invalid size.") }
        var message = [CChar](repeating: 0, count: 1024)
        var path = [Float](repeating: 0, count: frames * vocabulary.count)
        guard sk_read(reader, crops, crops.count, &path, frames, &message, 1024) == 1
        else { throw ReadingError(String(cString: message)) }
        return try Decoder.readings(path, vocabulary: vocabulary)
    }
}
